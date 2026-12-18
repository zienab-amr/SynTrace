using Microsoft.AspNetCore.Diagnostics.HealthChecks;
using SynTrace.Api.Audit;
using SynTrace.Api.Errors;
using SynTrace.Api.Health;
using SynTrace.Api.Realtime;
using SynTrace.Infrastructure.Services.Assistant;
using SynTrace.Infrastructure.Services.Knowledge;
using System.Security.Claims;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Authentication;
using SynTrace.Api.Authorization;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Api.Controllers;
using Scalar.AspNetCore;
using SynTrace.Application;
using SynTrace.Infrastructure;
using SynTrace.Infrastructure.Identity;
using Microsoft.AspNetCore.HttpOverrides;
using System.Net;


var builder = WebApplication.CreateBuilder(args);

var trustedProxy =
    builder.Configuration["ReverseProxy:KnownProxy"];

if (!string.IsNullOrWhiteSpace(trustedProxy))
{
    if (!IPAddress.TryParse(trustedProxy, out var proxyAddress))
    {
        throw new InvalidOperationException(
            "ReverseProxy:KnownProxy must contain a valid IP address.");
    }

    builder.Services.Configure<ForwardedHeadersOptions>(options =>
    {
        options.ForwardedHeaders =
            ForwardedHeaders.XForwardedFor |
            ForwardedHeaders.XForwardedProto;

        options.ForwardLimit = 1;

        options.KnownProxies.Clear();
        options.KnownIPNetworks.Clear();

        options.KnownProxies.Add(proxyAddress);
    });
}

// Add services to the container.
builder.Services.AddApplicationDI();
builder.Services.AddInfrastructureDI(builder.Configuration);
builder.Services.AddKnowledgeSources();
builder.Services.AddControllers();
builder.Services.AddProblemDetails(options =>
    options.CustomizeProblemDetails = context => ApiProblems.Enrich(context.HttpContext, context.ProblemDetails));
builder.Services.AddExceptionHandler<ApiExceptionHandler>();
builder.Services.AddScoped<AssistantProjectAccess>();
builder.Services.AddHttpClient(AssistantClient.HttpClientName)
    .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false });
builder.Services.AddHealthChecks()
    .AddCheck<SqlServerHealthCheck>("sql", tags: ["ready"], timeout: TimeSpan.FromSeconds(4))
    .AddCheck<RbacReadinessCheck>("rbac", tags: ["ready", "rbac"], timeout: TimeSpan.FromSeconds(8))
    .AddCheck<RabbitMqHealthCheck>("rabbitmq", tags: ["ready"], timeout: TimeSpan.FromSeconds(4))
    .AddCheck<PushConfigurationHealthCheck>("push-configuration", tags: ["push"], timeout: TimeSpan.FromSeconds(4));
builder.Services.AddSignalR();
builder.Services.AddSingleton<NotificationSubscriptions>();
builder.Services.AddHostedService<NotificationNotifier>();
builder.Services.AddHostedService<SynTrace.Infrastructure.Services.Notifications.PushDeliveryWorker>();
builder.Services.AddSingleton<ProjectStatusSubscriptions>();
builder.Services.AddSingleton<MeetingRoomSubscriptions>();
builder.Services.AddHostedService<MeetingRoomNotifier>();
builder.Services.AddHostedService<ProjectStatusNotifier>();
builder.Services.AddHostedService<PendingAssistantCleanupHostedService>();
builder.Services.AddHostedService<AssistantBackgroundNotifier>();
builder.Services.AddHostedService<CompaniesSnapshotHostedService>();
builder.Services.AddHostedService<SynTrace.Api.Health.LiveRoomAnalysisHostedService>();
builder.Services.AddHostedService<SynTrace.Api.Health.MeetingOperationRecoveryHostedService>();
builder.Services.AddHostedService<SynTrace.Api.Health.MeetingPdfRecoveryService>();
builder.Services.AddHostedService<SynTrace.Api.Health.LiveRoomFinalizationHostedService>();
builder.Services.AddHostedService<SynTrace.Api.Health.LiveRoomMediaRecoveryHostedService>();
builder.Services.AddScoped<IAuthorizationHandler, PermissionAuthorizationHandler>();
builder.Services.AddSingleton<IAuthorizationPolicyProvider, PermissionPolicyProvider>();
builder.Services.AddScoped<SynTrace.Infrastructure.Services.Platform.PlatformOrganizationService>();
builder.Services.AddSingleton<PlatformBrowserSessions>();
builder.Services.AddAuthentication().AddScheme<AuthenticationSchemeOptions, PlatformOperatorAuthenticationHandler>(
    PlatformOperatorAuthenticationHandler.SchemeName, _ => { });
builder.Services.AddAuthorizationBuilder().AddPolicy(PlatformOperatorAuthenticationHandler.PolicyName, policy =>
{
    policy.AddAuthenticationSchemes(PlatformOperatorAuthenticationHandler.SchemeName);
    policy.RequireAuthenticatedUser();
    policy.RequireClaim(PlatformOperatorAuthenticationHandler.OperatorClaim);
});

var frontendOrigins = builder.Configuration.GetSection("Cors:FrontendOrigins").Get<string[]>() ?? [];
builder.Services.AddCors(options =>
{
    options.AddPolicy("JiraOAuthTest", policy =>
    {
        policy.AllowAnyOrigin()
              .AllowAnyMethod()
              .AllowAnyHeader()
              .WithExposedHeaders(PermissionRefreshMiddleware.RefreshHeader, "Retry-After", ApiProblems.TraceHeader);
    });
    options.AddPolicy("ProjectStatusFrontend", policy =>
    {
        if (frontendOrigins.Length > 0)
            policy.WithOrigins(frontendOrigins).AllowAnyHeader().AllowAnyMethod().AllowCredentials();
    });
});

// Learn more about configuring OpenAPI at https://aka.ms/aspnet/openapi
builder.Services.AddOpenApi(options =>
{
    options.AddDocumentTransformer((document, context, cancellationToken) =>
    {
        document.Servers =
        [
            new Microsoft.OpenApi.OpenApiServer
            {
                Url = "/"
            }
        ];

        return Task.CompletedTask;
    });
});
builder.Services.AddRateLimiter(options =>
{
    options.RejectionStatusCode = StatusCodes.Status429TooManyRequests;
    options.OnRejected = async (context, ct) =>
    {
        var response = context.HttpContext.Response;
        if (context.Lease.TryGetMetadata(MetadataName.RetryAfter, out var retryAfter))
            response.Headers["Retry-After"] = Math.Max(1, (long)Math.Ceiling(retryAfter.TotalSeconds))
                .ToString(System.Globalization.CultureInfo.InvariantCulture);
        if (context.HttpContext.Request.Path.StartsWithSegments("/api") && !ct.IsCancellationRequested)
            await ApiProblems.WriteAsync(context.HttpContext, 429, ct);
    };
    options.AddPolicy("platform-login", context =>
        RateLimitPartition.GetFixedWindowLimiter(
            context.Connection.RemoteIpAddress?.ToString() ?? "unknown",
            _ => new FixedWindowRateLimiterOptions { PermitLimit = 10, Window = TimeSpan.FromMinutes(1) }));
    options.AddPolicy("platform-admin", context =>
        RateLimitPartition.GetFixedWindowLimiter(
            context.Connection.RemoteIpAddress?.ToString() ?? "unknown",
            _ => new FixedWindowRateLimiterOptions { PermitLimit = 30, Window = TimeSpan.FromMinutes(1) }));
    options.AddPolicy("meeting-guest", context =>
        RateLimitPartition.GetFixedWindowLimiter(
            context.Connection.RemoteIpAddress?.ToString() ?? "unknown",
            _ => new FixedWindowRateLimiterOptions { PermitLimit = 60, Window = TimeSpan.FromMinutes(1) }));
    options.AddPolicy("auth-sensitive", context =>
        RateLimitPartition.GetFixedWindowLimiter(
            context.Connection.RemoteIpAddress?.ToString() ?? "unknown",
            _ => new FixedWindowRateLimiterOptions { PermitLimit = 30, Window = TimeSpan.FromMinutes(1) }));
    // Each question costs an LLM call, so the limit is per employee.
    options.AddPolicy(AssistantController.RateLimitPolicy, context =>
        RateLimitPartition.GetFixedWindowLimiter(
            context.User.FindFirstValue(ClaimTypes.NameIdentifier) ?? "anonymous",
            _ => new FixedWindowRateLimiterOptions { PermitLimit = 20, Window = TimeSpan.FromMinutes(1) }));
});

var app = builder.Build();

// Record the actual TCP peer before forwarded headers can replace it.
var edgeRequestMarker = new object();
if (!string.IsNullOrWhiteSpace(trustedProxy))
{
    var edgeProxy = IPAddress.Parse(trustedProxy).MapToIPv6();
    app.Use(async (context, next) =>
    {
        if (context.Connection.RemoteIpAddress?.MapToIPv6().Equals(edgeProxy) == true)
            context.Items[edgeRequestMarker] = true;
        await next(context);
    });
    app.UseForwardedHeaders();
}

// Register before exception handling so authorization failures written by that handler
// receive the same refresh and cache-control headers as middleware-generated responses.
app.UseMiddleware<PermissionRefreshMiddleware>();
app.UseExceptionHandler();
// Fill only empty API error responses. Existing JSON contracts, redirects,
// webhook acknowledgements, streaming responses and successful 204s stay intact.
app.UseStatusCodePages(async status =>
{
    var http = status.HttpContext;
    if (http.Request.Path.StartsWithSegments("/api") &&
        !http.Request.Path.StartsWithSegments("/api/internal") &&
        !http.RequestAborted.IsCancellationRequested)
        await ApiProblems.WriteAsync(http, http.Response.StatusCode, http.RequestAborted);
});

// Configure the HTTP request pipeline.
if (app.Environment.IsDevelopment() || app.Configuration.GetValue<bool>("Diagnostics:EnableLocalApiDocs"))
{
    app.MapOpenApi();
    app.MapScalarApiReference();
}

app.UseHttpsRedirection();

app.UseRouting();

// Defense in depth: deny the configured public edge access to internal
// routes even if a proxy rule is changed or routing normalizes the path.
// Do not trust X-Forwarded-For, Host or any caller-supplied bypass header.
app.Use(async (context, next) =>
{
    if (context.Items.ContainsKey(edgeRequestMarker))
    {
        var template = (context.GetEndpoint() as RouteEndpoint)?.RoutePattern.RawText?.TrimStart('/');
        if (context.Request.Path.StartsWithSegments("/api/internal", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(template, "api/internal", StringComparison.OrdinalIgnoreCase) ||
            template?.StartsWith("api/internal/", StringComparison.OrdinalIgnoreCase) == true)
        {
            context.Response.StatusCode = StatusCodes.Status404NotFound;
            context.Response.Headers.CacheControl = "no-store";
            return;
        }
    }
    await next(context);
});

app.UseCors("JiraOAuthTest");

app.UseAuthentication();
app.UseMiddleware<ApiAuditMiddleware>();
app.UseAuthorization();

app.UseRateLimiter();

app.MapControllers();
app.MapHub<NotificationHub>(NotificationHub.Path, options => options.CloseOnAuthenticationExpiration = true).RequireAuthorization();
app.MapHub<ProjectStatusHub>(ProjectStatusHub.Path, options => options.CloseOnAuthenticationExpiration = true)
    .RequireCors("ProjectStatusFrontend");
app.MapHealthChecks("/health/live", new HealthCheckOptions { Predicate = _ => false }).AllowAnonymous();
app.MapHealthChecks("/health/ready", new HealthCheckOptions { Predicate = check => check.Tags.Contains("ready") }).AllowAnonymous();
app.MapHealthChecks("/health/rbac", new HealthCheckOptions { Predicate = check => check.Tags.Contains("rbac") }).AllowAnonymous();
app.MapHealthChecks("/health/push", new HealthCheckOptions { Predicate = check => check.Tags.Contains("push") }).AllowAnonymous();

app.Run();