// Local-only integration host. Never accepts a database name or remote server.
using Microsoft.Data.SqlClient;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;
using SynTrace.Api.Controllers;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;

var key = Environment.GetEnvironmentVariable("TRACE_TEST_KEY") ?? throw new InvalidOperationException("Missing test key");
var password = Environment.GetEnvironmentVariable("TRACE_TEST_SQL_PASSWORD");
var sql = !string.IsNullOrEmpty(password);
var catalog = "SynTraceCheck_" + Guid.NewGuid().ToString("N");
var builder = WebApplication.CreateBuilder(args);
builder.WebHost.UseUrls("http://127.0.0.1:18993");
await using var memory = new SqliteConnection("Data Source=:memory:");
if (!sql) await memory.OpenAsync();
builder.Services.AddDbContext<SynTraceDbContext>(o =>
{
    if (!sql) o.UseSqlite(memory);
    else
    {
        var cs = new SqlConnectionStringBuilder { DataSource="127.0.0.1,1433", UserID="sa",
            Password=password, InitialCatalog=catalog, Pooling=false };
        cs["TrustServerCertificate"]=true;
        o.UseSqlServer(cs.ConnectionString);
    }
});
builder.Services.Configure<AiServiceOptions>(o => o.ApiKey = key);
builder.Services.AddControllers().AddApplicationPart(typeof(InternalTraceabilityController).Assembly);
builder.Logging.SetMinimumLevel(LogLevel.Warning);
var app = builder.Build();
var company = Guid.NewGuid().ToString("N");
var project = Guid.NewGuid().ToString();
var client = Guid.NewGuid().ToString();
var user = Guid.NewGuid().ToString();
var source = Guid.NewGuid();
var now = DateTime.UtcNow;
using var scope = app.Services.CreateScope();
var db = scope.ServiceProvider.GetRequiredService<SynTraceDbContext>();
var doc = new KnowledgeSource { Id=source, CompanyId=company, ClientId=client, ProjectId=project,
    CreatedByEmployeeId=user, Kind=KnowledgeSourceKind.Requirements, CurrentVersion=1, PublishedVersion=1,
    Revision=1, CreatedAtUtc=now, UpdatedAtUtc=now };
async Task SaveChange()
{
    db.Add(new TraceabilityChange { CompanyId=company, CreatedAtUtc=DateTime.UtcNow });
    await db.SaveChangesAsync();
}
app.Use(async (ctx,next) =>
{
    var path = ctx.Request.Path;
    if (ctx.Request.Headers["X-Internal-Api-Key"].ToString() != key ||
        !(path.StartsWithSegments("/api/internal/traceability") ||
          path.StartsWithSegments("/api/internal/organizations") || path.StartsWithSegments("/fixture")))
    {
        ctx.Response.StatusCode = 404;
        return;
    }
    await next();
});
app.MapGet("/fixture", () => company);
app.MapPost("/fixture/withdraw", async () =>
{
    doc.Withdrawn = true;
    await SaveChange();
});
app.MapControllers();
try
{
    if (sql) await db.Database.MigrateAsync();
    else await db.Database.EnsureCreatedAsync();
    db.Add(new Company { CompanyId=company, CompanyName="Fixture" });
    db.Add(new Client { CompanyId=company, ClientId=client, ClientName="Customer" });
    db.Add(new Employee { CompanyId=company, Id=user, FirstName="Test", LastName="Reviewer" });
    db.Add(new Project { CompanyId=company, ClientId=client, ProjectId=project, ProjectName="Sample" });
    await db.SaveChangesAsync();
    db.Add(doc);
    db.Add(new KnowledgeSourceVersion { SourceId=source, Number=1, Title="Review", Text="Allow cancellation",
        MediaType="text/plain", CreatedByEmployeeId=user, CreatedAtUtc=now, ReviewedAtUtc=now,
        ReviewedByEmployeeId=user, Status=KnowledgeSourceStatus.Published });
    db.Add(new KnowledgeEvidence { Id=Guid.NewGuid(), SourceId=source, Version=1,
        Kind=KnowledgeEvidenceKind.Requirement, Text="Allow cancellation", Quote="Allow cancellation",
        Decision=KnowledgeEvidenceDecision.Approved });
    await SaveChange();
    await app.StartAsync();
    Console.WriteLine("READY");
    using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(8));
    await app.WaitForShutdownAsync(timeout.Token);
}
finally
{
    if (sql) await db.Database.EnsureDeletedAsync();
}
