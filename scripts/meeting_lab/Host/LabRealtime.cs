using System.Text;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Identity;
using Microsoft.IdentityModel.Tokens;
using SynTrace.Api.Realtime;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Interfaces;
using SynTrace.Infrastructure.Identity;
using SynTrace.Infrastructure.Persistence.Context;

// Enabled only by the disposable host. Independent passwords, SQL sessions and
// signing material are created for each run. No product config or shared key.
internal static class LabRealtime
{
    public static void Configure(WebApplicationBuilder builder)
    {
        var services = builder.Services;
        var configuration = builder.Configuration;
        var signing = Convert.ToHexString(System.Security.Cryptography.RandomNumberGenerator.GetBytes(48));
        configuration["jwt:key"] = signing;
        configuration["jwt:issuer"] = "meeting-loopback";
        configuration["jwt:audience"] = "lab-app";
        configuration["jwt:DurationInDays"] = Environment.GetEnvironmentVariable("LAB_OBSERVE") is null ? "0.02" : "0.05";
        services.AddIdentity<Employee, Role>().AddEntityFrameworkStores<SynTraceDbContext>();
        services.AddScoped<ITokenService, TokenService>();
        services.AddScoped<LoginService>();
        services.AddAuthentication(o =>
        {
            o.DefaultAuthenticateScheme = JwtBearerDefaults.AuthenticationScheme;
            o.DefaultChallengeScheme = JwtBearerDefaults.AuthenticationScheme;
        }).AddJwtBearer(o =>
        {
            o.Events.OnTokenValidated = JwtSessionValidator.ValidateAsync;
            o.Events.OnMessageReceived = ctx =>
            {
                var req = ctx.HttpContext.Request;
                if (req.Path == ProjectStatusHub.Path && string.IsNullOrWhiteSpace(req.Headers.Authorization)
                    && req.Query.TryGetValue("access_token", out var value) && value.Count == 1)
                    ctx.Token = value[0];
                return Task.CompletedTask;
            };
            o.TokenValidationParameters = new TokenValidationParameters
            {
                ValidateIssuer = true, ValidateAudience = true, ValidateLifetime = true,
                ValidateIssuerSigningKey = true, ClockSkew = TimeSpan.Zero,
                ValidIssuer = configuration["jwt:issuer"], ValidAudience = configuration["jwt:audience"],
                IssuerSigningKey = new SymmetricSecurityKey(Encoding.UTF8.GetBytes(signing))
            };
        });
        services.AddAuthorization();
        services.AddSignalR();
        services.AddSingleton<ProjectStatusSubscriptions>();
        services.AddSingleton<MeetingRoomSubscriptions>();
        services.AddHostedService<MeetingRoomNotifier>();
    }

    public static void Seed(IServiceProvider services, Employee employee, int index)
    {
        var password = Environment.GetEnvironmentVariable(index == 0 ? "LAB_HOST_PASS" : "LAB_MEMBER_PASS");
        if (password is not { Length: >= 32 }) throw new InvalidOperationException("No temporary passphrase");
        string email = index == 0 ? "host@meeting.invalid" : "member@meeting.invalid";
        employee.UserName = employee.Email = email;
        employee.NormalizedEmail = employee.NormalizedUserName = email.ToUpperInvariant();
        employee.EmailConfirmed = true;
        employee.SecurityStamp = Guid.NewGuid().ToString("N");
        employee.PasswordHash = services.GetRequiredService<IPasswordHasher<Employee>>().HashPassword(employee, password);
    }

    public static void Map(WebApplication app, string project)
    {
        app.MapHub<ProjectStatusHub>(ProjectStatusHub.Path);
        app.MapPost("/lab/login", (LoginRequestDTO request, LoginService login) => login.GetEmployeeByEmail(request));
        var lab = app.MapGroup("/lab").RequireAuthorization();
        if (Environment.GetEnvironmentVariable("LAB_OBSERVE") is { } directory)
        {
            // Android reports progress only. This endpoint never supplies any meeting data.
            lab.MapPost("/timing/{id:guid}", (Guid id, Reading reading) =>
            {
                var stamp = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                File.AppendAllText(Path.Combine(directory, "timing"), $"{id} {stamp} {reading.Through} {reading.Cards}\n");
                return new { finish = File.Exists(Path.Combine(directory, "finish")) };
            });
        }
        lab.MapGet("/project", () => new { projectId = project, projectName = "Engineering sandbox" });
        lab.MapPost("/start", async (IMeetingRoomService rooms, CancellationToken ct) =>
        {
            var room = await rooms.CreateAsync(new(project, "SignalR exercise"), ct);
            var live = await rooms.StartAsync(room.Id, ct);
            return new { live.Id };
        });
        lab.MapPost("/end/{id:guid}", (Guid id, IMeetingRoomService rooms, CancellationToken ct) => rooms.EndAsync(id, ct));
        lab.MapGet("/state/{id:guid}", (Guid id, IMeetingCopilotService copilot, CancellationToken ct) => copilot.GetAsync(id, ct));
        lab.MapPost("/logout", async (LabLogout request, ITokenService tokens) =>
        {
            await tokens.LogoutAsync(request.RefreshToken);
            return Results.Ok(new { loggedOut = true });
        });
    }

    public sealed record Reading(int Through, int Cards);
    public sealed record LabLogout(string RefreshToken);
}
