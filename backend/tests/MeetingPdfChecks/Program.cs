using System.Net;
using System.Net.Http.Json;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;
using SynTrace.Api.Health;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;

const string local = "72a2ddac-aac5-4307-a048-05976b4526a1";
static bool InScope(string project, string jira = "QA") =>
    MeetingOperationPolicy.IsPublicationProjectInScope([local, "QA", "custom"], ["QA"], project, jira);
if (!InScope(local) || !InScope(local.ToUpperInvariant()) || !InScope("QA") ||
    InScope("72A2DDAC-AAC5-4307-A048-05976B4526A2") || InScope("CUSTOM") || InScope("qa") ||
    InScope(local, "qa") || InScope(local.ToUpperInvariant(), "OTHER") ||
    InScope(" " + local) || InScope("{" + local + "}") || InScope(local.Replace("-", "")) ||
    MeetingOperationPolicy.IsPublicationProjectInScope([], ["QA"], local, "QA") ||
    MeetingOperationPolicy.IsPublicationProjectInScope([local], [], local.ToUpperInvariant(), "QA"))
    throw new Exception("Unexpected meeting publication project access");
Console.WriteLine("PASS publication GUID casing, exact Jira keys and missing project scopes");

await using var conn = new SqliteConnection("Data Source=:memory:");
await conn.OpenAsync();
var options = new DbContextOptionsBuilder<SynTraceDbContext>().UseSqlite(conn).Options;
await using var db = new SynTraceDbContext(options);
await db.Database.ExecuteSqlRawAsync("""
    CREATE TABLE MeetingOriginalPdfs (
        SourceId TEXT PRIMARY KEY, CompanyId TEXT NOT NULL, ProjectKey TEXT NOT NULL,
        Content BLOB NOT NULL, UploadedAt TEXT NOT NULL, CheckAfterUtc TEXT, MissingOnce INTEGER NOT NULL
    )
    """);
var now = DateTime.UtcNow;
var items = db.Set<MeetingOriginalPdf>();
var id = Guid.NewGuid();
items.Add(new MeetingOriginalPdf { SourceId=id, CompanyId="lab", ProjectKey="P", Content=[1,2,3], CheckAfterUtc=now });
items.Add(new MeetingOriginalPdf { SourceId=Guid.NewGuid(), CompanyId="other", ProjectKey="P", Content=[4] });
await db.SaveChangesAsync();
db.ChangeTracker.Clear();
using var handler = new Probe();
using var client = new HttpClient(handler);
var settings = new AiServiceOptions { BaseUrl="http://localhost", ApiKey="test" };
async Task Check(int minutes, bool? exists, bool marked, string project="P")
{
    handler.Reply = exists is null ? new HttpResponseMessage(HttpStatusCode.NotFound) :
        new HttpResponseMessage(HttpStatusCode.OK) { Content=JsonContent.Create(new
        {companyId="lab", projectKey=project, sourceId=id, present=exists}) };
    await MeetingPdfRecoveryService.ReconcileAsync(db, client, settings, now.AddMinutes(minutes), default);
    var row=await items.IgnoreQueryFilters().AsNoTracking().SingleAsync(r => r.SourceId==id);
    if (row.MissingOnce != marked || !row.Content.SequenceEqual(new byte[]{1,2,3}))
        throw new Exception("Unexpected state or damaged original");
}
await Check(0, null, false);
await Check(10, false, false, "different");
await Check(20, false, true);
await Check(21, false, true);
await Check(30, true, false);
if (await items.IgnoreQueryFilters().AnyAsync(r => r.CheckAfterUtc != null)) throw new Exception("Not resolved");
await items.IgnoreQueryFilters().Where(r => r.SourceId == id)
    .ExecuteUpdateAsync(s => s.SetProperty(r => r.CheckAfterUtc, now));
await Check(40, false, true);
handler.Reply = new HttpResponseMessage(HttpStatusCode.OK) { Content=JsonContent.Create(new
    {companyId="lab", projectKey="P", sourceId=id, present=false}) };
await MeetingPdfRecoveryService.ReconcileAsync(db, client, settings, now.AddMinutes(50), default);
if ((await items.IgnoreQueryFilters().SingleAsync()).CompanyId != "other") throw new Exception("Wrong deletion");
Console.WriteLine("PASS PDF recovery, access scope, missing acknowledgements, late success and deletion");

await MeetingRecoveryChecks.RunAsync(db);

sealed class Probe : HttpMessageHandler
{
    public HttpResponseMessage Reply { get; set; } = null!;
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        if (!request.Headers.Contains("X-Internal-Api-Key") || !request.RequestUri!.Query.Contains("companyId=lab&projectKey=P"))
            throw new Exception("Invalid scope");
        return Task.FromResult(Reply);
    }
}
