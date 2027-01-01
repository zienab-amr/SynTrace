// Single synthetic meeting. Only loopback and a fresh, randomized SQL catalog are accepted.
using System.Security.Claims;
using Microsoft.AspNetCore.Identity;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using SynTrace.Api.Controllers;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.ExternalServices;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Repositories;
using SynTrace.Infrastructure.Services.Assistant;
using SynTrace.Infrastructure.Services.Authorization;
using SynTrace.Infrastructure.Services.Meetings;

string Required(string name) => Environment.GetEnvironmentVariable(name) is { Length: >= 32 } v
    ? v : throw new InvalidOperationException("Missing fixture credential");
var key = Required("LAB_INTERNAL");
var company = Guid.NewGuid().ToString("N");
var project = Guid.NewGuid().ToString();
var customer = Guid.NewGuid().ToString();
string[] names = ["Mona", "Nora", "Omar", "Sam"];
var longCall = Environment.GetEnvironmentVariable("LAB_OBSERVE") is not null;
if (longCall) names = [.. names, "Laila"];
var users = names.Select(_ => Guid.NewGuid().ToString()).ToArray();
var builder = WebApplication.CreateBuilder();
builder.Logging.ClearProviders();
builder.WebHost.UseUrls("http://127.0.0.1:18993");
var sql = new SqlConnectionStringBuilder
{
    DataSource = "127.0.0.1,1433", UserID = "sa", Password = Required("MSSQL_SA_PASSWORD"),
    InitialCatalog = "Lab_" + Guid.NewGuid().ToString("N"), Pooling = false
};
sql["TrustServerCertificate"] = true;
var services = builder.Services;
services.AddDbContext<SynTraceDbContext>(o => o.UseSqlServer(sql.ConnectionString));
services.AddHttpContextAccessor();
services.AddScoped<ICurrentTenant, CurrentTenant>();
services.AddScoped<ICurrentEmployee, CurrentEmployee>();
services.AddScoped<EmployeePermissionReader>();
services.AddScoped<ProjectIntegrationAccess>();
services.AddScoped<IEffectivePermissionService, EffectivePermissionService>();
services.AddScoped<IMeetingPermissionService>(sp =>
    new MeetingPermissionService(sp.GetRequiredService<IEffectivePermissionService>(), null!));
services.AddScoped<IMeetingRoomService, MeetingRoomService>();
services.AddScoped<IMeetingParticipantService, MeetingParticipantService>();
services.AddScoped<IMeetingGuestService, MeetingGuestService>();
services.AddScoped<IMeetingTranscriptService, MeetingTranscriptService>();
services.AddScoped<ILiveKitTokenIssuer, LiveKitTokenIssuer>();
services.AddHttpClient<ILiveKitRoomClient, LiveKitRoomClient>()
    .ConfigurePrimaryHttpMessageHandler(() => new LocalMedia());
services.AddDataProtection();
services.AddScoped<AssistantProjectAccess>();
services.AddScoped<IEmployeeIdentityLookupRepository, EmployeeIdentityLookupRepository>();
services.AddScoped<AssistantAccessContextProvider>();
services.AddScoped<AssistantTraceabilityGrant>();
services.AddScoped<LiveRoomCopilotAccess>();
services.AddScoped<LiveRoomAnalysisProcessor>();
services.AddScoped<MeetingAnalysisTranscriptReader>();
services.AddScoped<IMeetingCopilotService, LiveRoomCopilotService>();
services.AddScoped<LiveRoomFinalizationProcessor>();
services.Configure<LiveKitOptions>(o =>
{
    o.Enabled = true;
    o.Url = "wss://127.0.0.1:7880";
    o.ApiKey = Required("LAB_MEDIA_ID");
    o.ApiSecret = Required("LAB_MEDIA_SECRET");
});
services.Configure<AiServiceOptions>(o =>
{
    o.ApiKey = key;
    o.BaseUrl = "http://127.0.0.1:18000";
    o.TimeoutSeconds = 160;
    o.EnableMeetingContract = true;
    // Exercise the same immutable, permission-checked range on assist, ask, wrap and finalization.
    o.EnableMeetingOperationRecovery = true;
    o.EnableIncrementalMeetingTranscript = true;
});
services.AddControllers().AddApplicationPart(typeof(InternalMeetingCaptureController).Assembly);
var realtime = Environment.GetEnvironmentVariable("LAB_REALTIME") == "1";
if (realtime) LabRealtime.Configure(builder);
var publication = realtime && Environment.GetEnvironmentVariable("LAB_PUBLICATION") == "1";
if (longCall && publication) throw new InvalidOperationException("Observation cannot use simulated publication");
var boundary = publication ? new LabPublication(project, company) : null;
boundary?.Configure(services);
var app = builder.Build();
using (var scope = app.Services.CreateScope())
{
    var db = scope.ServiceProvider.GetRequiredService<SynTraceDbContext>();
    await db.Database.MigrateAsync();
    db.Add(new Company { CompanyId = company, CompanyName = "Lab" });
    db.Add(new Client { CompanyId = company, ClientId = customer, ClientName = "Fixture" });
    var local = new Project { CompanyId = company, ClientId = customer, ProjectId = project, ProjectName = "Demo" };
    if (publication)
    {
        LabPublication.Seed(scope.ServiceProvider, db, local, users[0]);
        var reviewer = new Role { CompanyId = company, Name = "Reviewer", NormalizedName = "REVIEWER" };
        db.Add(reviewer);
        foreach (var permission in new[] { MeetingPermission.Approve, MeetingPermission.PublishJiraTasks })
            db.Add(new IdentityRoleClaim<string> { RoleId = reviewer.Id, ClaimValue = permission,
                ClaimType = PermissionCatalog.Find(permission)!.ClaimType });
        db.Add(new IdentityUserRole<string> { RoleId = reviewer.Id, UserId = users[0] });
    }
    db.Add(local);
    var role = new Role { CompanyId = company, Name = "Tester", NormalizedName = "TESTER" };
    db.Add(role);
    foreach (var permission in new[] { PermissionKeys.Projects.Read, PermissionKeys.Projects.AccessAll,
        MeetingPermission.Create, MeetingPermission.ReadPending, MeetingPermission.ManageLiveSessions,
        MeetingPermission.UseAgent, MeetingPermission.ReadApproved, PermissionKeys.Assistant.Use })
        db.Add(new IdentityRoleClaim<string> { RoleId = role.Id, ClaimValue = permission,
            ClaimType = PermissionCatalog.Find(permission)!.ClaimType });
    for (var i = 0; i < users.Length; i++)
    {
        var person = new Employee { CompanyId = company, Id = users[i], FirstName = names[i], LastName = "Lab" };
        if (realtime && i < 2) LabRealtime.Seed(scope.ServiceProvider, person, i);
        db.Add(person);
        db.Add(new IdentityUserRole<string> { RoleId = role.Id, UserId = users[i] });
    }
    await db.SaveChangesAsync();
}
if (realtime)
{
    app.UseRouting();
    app.UseAuthentication();
}
app.Use(async (ctx, next) =>
{
    var path = ctx.Request.Path;
    if (realtime && (path.StartsWithSegments("/lab") || path.StartsWithSegments("/hubs/project-status")
        || path.StartsWithSegments("/api/meeting-rooms") || path == "/api/permissions/me"
        || (publication && path.StartsWithSegments("/api/meetings"))))
    {
        try { await next(); }
        catch (RequestFailureException e) {
            if (publication) Console.WriteLine("LAB API " + e.StatusCode + " " +
                new System.Diagnostics.StackTrace(e, true).GetFrame(0)?.GetFileLineNumber());
            ctx.Response.StatusCode = e.StatusCode;
        }
        catch (Exception e)
        {
            Console.WriteLine("Lab exception " + e.GetBaseException().GetType().Name);
            ctx.Response.StatusCode = 500;
        }
        return;
    }
    if (ctx.Request.Headers["X-Internal-Api-Key"].ToString() != key ||
        !(path.StartsWithSegments("/api/internal/meetings") ||
          path.StartsWithSegments("/api/internal/organizations") || path.StartsWithSegments("/fixture")))
    {
        ctx.Response.StatusCode = 404;
        return;
    }
    var i = path.StartsWithSegments("/fixture/join") && int.TryParse(ctx.Request.RouteValues["i"]?.ToString(), out var n)
        && n >= 0 && n < users.Length ? n : 0;
    ctx.User = new ClaimsPrincipal(new ClaimsIdentity([
        new Claim("CompanyId", company), new Claim(ClaimTypes.NameIdentifier, users[i])], "Fixture"));
    try { await next(); }
    catch (RequestFailureException e) { ctx.Response.StatusCode = e.StatusCode; }
    catch (Exception e)
    {
        Console.WriteLine("Fixture exception " + e.GetBaseException().GetType().Name);
        ctx.Response.StatusCode = 500;
    }
});
if (realtime)
{
    app.UseAuthorization();
    LabRealtime.Map(app, project);
}
app.MapControllers();
app.MapGet("/fixture/ready", () => Results.Ok());
app.MapGet("/fixture/context", () => new { company, project });
app.MapPost("/fixture/assist/{id:guid}", async (Guid id, LiveRoomAnalysisProcessor processor,
    IMeetingCopilotService copilot, CancellationToken ct) =>
{
    if ((await processor.PendingAsync(ct)).Contains(id))
        await processor.ProcessAsync(id, ct);
    return await copilot.GetAsync(id, ct);
});
app.MapPost("/fixture/ask/{id:guid}", (Guid id, IMeetingCopilotService copilot, CancellationToken ct) =>
    copilot.AskAsync(id, new("How much time do we have for the migration?"), ct));
app.MapPost("/fixture/wrap/{id:guid}", (Guid id, IMeetingCopilotService copilot, CancellationToken ct) =>
    copilot.WrapUpAsync(id, ct));
app.MapPost("/fixture/start", async (IMeetingRoomService rooms, CancellationToken ct) =>
{
    var room = await rooms.CreateAsync(new(project, "Billing review"), ct);
    return await rooms.StartAsync(room.Id, ct);
});
app.MapPost("/fixture/join/{i:int:range(0,4)}/{id:guid}", (int i, Guid id, IMeetingRoomService rooms, CancellationToken ct) =>
{
    if (i >= users.Length) throw new InvalidOperationException();
    return rooms.JoinAsync(id, new(i != 3), ct);
});
app.MapPost("/fixture/end/{id:guid}", (Guid id, IMeetingRoomService rooms, CancellationToken ct) =>
    rooms.EndAsync(id, ct));
app.MapGet("/fixture/segments/{id:guid}", (Guid id, SynTraceDbContext db) =>
    db.MeetingTranscriptSegments.AsNoTracking().Where(s => s.MeetingRoomId == id)
        .OrderBy(s => s.SequenceNumber).Select(s => new { s.SequenceNumber, s.ParticipantId, s.Text, s.StartOffsetMs, s.EndOffsetMs }).ToListAsync());
app.MapPost("/fixture/process/{id:guid}", async (Guid id, LiveRoomFinalizationProcessor processor,
    SynTraceDbContext db, CancellationToken ct) =>
{
    await processor.ProcessAsync(id, ct);
    var room = await db.MeetingRooms.AsNoTracking().SingleAsync(r => r.Id == id, ct);
    if (room.ProcessingStatus == MeetingProcessingStatus.Completed && !room.CaptureIncomplete &&
        room.NextTranscriptSequence == 2 && room.AnalysisSourceId == "live-" + room.AiSessionId)
        boundary?.BindSource(room.AnalysisSourceId!);
    return new { company, project, room.AnalysisSourceId, room.CaptureIncomplete,
        status = room.ProcessingStatus.ToString(), error = room.AiAnalysisError != null };
});
await app.RunAsync();

sealed class LocalMedia : HttpClientHandler
{
    public LocalMedia() { AllowAutoRedirect = false; UseProxy = false; }

    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        if (request.RequestUri is not { Scheme: "https", Host: "127.0.0.1", Port: 7880 })
            throw new InvalidOperationException("Only the local test room is permitted");
        request.RequestUri = new UriBuilder(request.RequestUri) { Scheme = "http" }.Uri;
        return base.SendAsync(request, ct);
    }
}
