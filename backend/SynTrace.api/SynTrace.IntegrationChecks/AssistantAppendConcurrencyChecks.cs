using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Exceptions;
using SynTrace.Application.Services;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Repositories;
using SynTrace.Infrastructure.Services.Assistant;

// SYNT-894: real conversation persistence, separate request DbContexts, controlled AI HTTP
// responses, and deterministic ordering. No external AI, production data or sleeps.
internal static class AssistantAppendConcurrencyChecks
{
    private static readonly TimeSpan Deadline = TimeSpan.FromSeconds(15);

    public static async Task RunAsync()
    {
        await CheckMergedTurnAsync(2);
        await CheckMergedTurnAsync(3);
        await CheckAiCancellationAsync();
        await CheckConcurrencyConflictAsync();
    }

    private static async Task CheckMergedTurnAsync(int count)
    {
        await using var fixture = await Fixture.CreateAsync();
        var root = Guid.NewGuid().ToString();
        var requests = new List<Task<SynTrace.Application.DTOs.Responses.AssistantAskResponseDTO>>();
        var calls = new List<AiCall>();
        var questions = new[] { "status SYNT-1", "ومين عليها؟", "وميعادها إمتى؟" };
        var quotes = new[] { "first quote", "second quote", "third quote" };
        try
        {
            for (var i = 0; i < count; i++)
            {
                requests.Add(fixture.AskAsync(questions[i], i == 0 ? root : Guid.NewGuid().ToString(),
                    i == 0 ? null : root, [quotes[i]]));
                calls.Add(await fixture.Ai.NextAsync());
                var latest = calls[i];
                Check(latest.Question == questions[i] &&
                    latest.AddedTo.SequenceEqual(questions.Take(i)) &&
                    latest.QuotedExcerpts.SequenceEqual(quotes.Take(i + 1)),
                    "The latest AI call must carry the full ordered question and quote context.");
                Check(latest.ConversationId == fixture.ChatId && latest.HistoryCount == 0,
                    "Pending roots must not be replayed as answered history.");
                if (i > 0)
                {
                    Check(calls[i - 1].Token.IsCancellationRequested,
                        "Appending must cancel the previous generation token.");
                    Check(fixture.Ai.Deletes.Contains(calls[i - 1].Correlation),
                        "Append must DELETE the superseded correlation, not the new one.");
                }
                var pending = (await fixture.RowsAsync()).Single();
                Check(pending.Status == "pending" && pending.ClientMessageId == root &&
                    pending.Question == string.Join("\n", questions.Take(i + 1)) &&
                    pending.CorrelationId == latest.Correlation,
                    "Every append must update the same persisted pending root before AI responds.");
            }

            Check(calls.Select(c => c.Correlation).Distinct().Count() == count,
                "Every generation needs a distinct correlation ID.");
            await ExpectStatus(409, () => fixture.AskAsync("duplicate root", root));

            // The latest generation wins even if the older HTTP handlers ignore cancellation
            // and deliberately return successful, stale answers afterwards.
            calls[^1].Reply("winning answer");
            var winner = await requests[^1].WaitAsync(Deadline);
            for (var i = count - 2; i >= 0; i--)
            {
                calls[i].Reply("stale answer " + i);
                await ExpectCancelled(requests[i]);
            }
            var saved = (await fixture.RowsAsync()).Single();
            Check(saved.ConversationMessageId == winner.MessageId && saved.SequenceNumber == 1 &&
                saved.Status == "answered" && saved.Answer == "winning answer" &&
                saved.Question == string.Join("\n", questions.Take(count)) &&
                saved.CorrelationId == calls[^1].Correlation,
                "Only the latest answer may survive; all fast questions form a single DB row.");
            Check(!fixture.Ai.Deletes.Contains(calls[^1].Correlation) &&
                fixture.Ai.Deletes.All(id => calls.Take(count - 1).Any(c => c.Correlation == id)),
                "Cancellation requests must never target the winning generation.");

            // A process restart must not turn the same client root into a new AI generation.
            await ExpectStatus(409, () => fixture.AskAsync("replayed root", root,
                store: new PendingAssistantTurnStore()));
            Check((await fixture.RowsAsync()).Count == 1 && fixture.Ai.CallCount == count,
                "Duplicate roots must not persist a second row or reach AI after a restart.");

            // A follow-up that arrives after the first turn has answered is a new turn.
            var late = fixture.AskAsync("next question", Guid.NewGuid().ToString(), root);
            var lateCall = await fixture.Ai.NextAsync();
            Check(lateCall.AddedTo.Length == 0 && lateCall.HistoryCount == 1,
                "A late append should see the completed turn as history, not replace it.");
            lateCall.Reply("next answer");
            await late.WaitAsync(Deadline);
            var rows = await fixture.RowsAsync();
            Check(rows.Count == 2 && rows[0].Answer == "winning answer" &&
                rows[1].SequenceNumber == 2 && rows[1].Answer == "next answer",
                "A late follow-up must keep the completed root and create one new ordered turn.");
        }
        finally
        {
            fixture.Ai.ReleaseAll();
        }
    }

    private static async Task CheckAiCancellationAsync()
    {
        await using var fixture = await Fixture.CreateAsync();
        try
        {
            var root = Guid.NewGuid().ToString();
            var request = fixture.AskAsync("cancelled question", root);
            var call = await fixture.Ai.NextAsync();
            call.Fail(HttpStatusCode.Conflict);
            await ExpectStatus(409, () => request);
            var failed = (await fixture.RowsAsync()).Single();
            Check(failed.Status == "failed" && failed.Answer == "" &&
                failed.CorrelationId == call.Correlation,
                "AI HTTP 409 must map to a failed turn and application 409, not an answered turn.");

            var retry = fixture.AskAsync("retry question", Guid.NewGuid().ToString());
            var next = await fixture.Ai.NextAsync();
            Check(next.HistoryCount == 0, "Failed turns must not enter AI history.");
            next.Reply("retry answer");
            await retry.WaitAsync(Deadline);
            var rows = await fixture.RowsAsync();
            Check(rows.Count == 2 && rows[0].Status == "failed" && rows[1].Status == "answered" &&
                rows[1].Answer == "retry answer" && rows[1].SequenceNumber == 2,
                "Retry with a new client ID must preserve the failed record and save just one new answer.");
        }
        finally { fixture.Ai.ReleaseAll(); }
    }

    private static async Task CheckConcurrencyConflictAsync()
    {
        await using var fixture = await Fixture.CreateAsync();
        try
        {
            var root = Guid.NewGuid().ToString();
            var request = fixture.AskAsync("original question", root);
            var call = await fixture.Ai.NextAsync();

            // Simulate a competing writer using a real relational UPDATE. SQLite does not
            // auto-generate SQL Server rowversion, so advance the token explicitly.
            await fixture.AdvanceRowVersionAsync();
            call.Reply("must roll back");
            await ExpectStatus(409, () => request);
            var pending = (await fixture.RowsAsync()).Single();
            Check(pending.Status == "pending" && pending.Answer == "" &&
                pending.CorrelationId == call.Correlation,
                "Optimistic concurrency failure must roll back the stale answer.");

            // Retry by appending to the still-pending root from a new request scope.
            var retry = fixture.AskAsync("retry detail", Guid.NewGuid().ToString(), root);
            var next = await fixture.Ai.NextAsync();
            Check(next.AddedTo.SequenceEqual(new[] { "original question" }) &&
                fixture.Ai.Deletes.Contains(call.Correlation),
                "Conflict recovery must target the original pending correlation.");
            next.Reply("recovered answer");
            await retry.WaitAsync(Deadline);
            var saved = (await fixture.RowsAsync()).Single();
            Check(saved.ClientMessageId == root && saved.Status == "answered" &&
                saved.Answer == "recovered answer" && saved.CorrelationId == next.Correlation,
                "Conflict recovery must persist one correct answer without a duplicate root.");
        }
        finally { fixture.Ai.ReleaseAll(); }
    }

    private static async Task ExpectStatus(int status, Func<Task> action)
    {
        try { await action().WaitAsync(Deadline); }
        catch (RequestFailureException ex) when (ex.StatusCode == status) { return; }
        throw new InvalidOperationException($"Expected application HTTP {status}.");
    }

    private static async Task ExpectCancelled(Task request)
    {
        try { await request.WaitAsync(Deadline); }
        catch (OperationCanceledException) { return; }
        throw new InvalidOperationException("Superseded request must not return a successful answer.");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class Fixture : IAsyncDisposable
    {
        private readonly SqliteConnection connection = new("Data Source=:memory:");
        private readonly PendingAssistantTurnStore store = new();
        private readonly TestTenant tenant = new();
        private readonly TestEmployee employee = new();
        private DbContextOptions<SynTraceDbContext> Options =>
            new DbContextOptionsBuilder<SynTraceDbContext>().UseSqlite(connection).Options;
        public string ChatId { get; } = Guid.NewGuid().ToString();
        public ControlledAi Ai { get; } = new();

        public static async Task<Fixture> CreateAsync()
        {
            var f = new Fixture();
            try
            {
                await f.connection.OpenAsync();
                await using var db = new SynTraceDbContext(f.Options, f.tenant);
                await db.Database.EnsureCreatedAsync();
                db.Companies.Add(new Company { CompanyId = f.tenant.CompanyId, CompanyName = "Test" });
                db.Employees.Add(new Employee { Id = f.employee.EmployeeId, CompanyId = f.tenant.CompanyId,
                    UserName = "owner", FirstName = "Test", LastName = "Owner" });
                await db.SaveChangesAsync();
                var now = DateTime.UtcNow;
                await db.Database.ExecuteSqlInterpolatedAsync($"""
                    INSERT INTO Conversations (Id, CompanyId, EmployeeId, Title, NextSequenceNumber, RowVersion, CreatedAt, UpdatedAt)
                    VALUES ({f.ChatId}, {f.tenant.CompanyId}, {f.employee.EmployeeId}, {"test chat"}, {1L}, X'0000000000000001', {now}, {now})
                    """);
                return f;
            }
            catch { await f.DisposeAsync(); throw; }
        }

        public async Task<SynTrace.Application.DTOs.Responses.AssistantAskResponseDTO> AskAsync(
            string question, string clientId, string? appendTo = null, IReadOnlyList<string>? quotes = null,
            PendingAssistantTurnStore? store = null)
        {
            // Separate scope per HTTP request, sharing only the pending registry and database.
            await using var db = new SynTraceDbContext(Options, tenant);
            var client = new AssistantClient(Ai, Microsoft.Extensions.Options.Options.Create(new AiServiceOptions
            {
                BaseUrl = "https://ai.example.test", ApiKey = "test-key", TimeoutSeconds = 60
            }), NullLogger<AssistantClient>.Instance);
            var service = new AssistantConversationService(new ConversationRepository(db, employee, tenant),
                new UnitOfWork(db), tenant, employee, new TestAccess(), client, store ?? this.store);
            return await service.AskAsync(question, ChatId, null, appendTo, clientId, quotes, default);
        }

        public async Task<List<ConversationMessage>> RowsAsync()
        {
            await using var db = new SynTraceDbContext(Options, tenant);
            return await db.ConversationMessages.AsNoTracking().Where(m => m.ConversationId == ChatId)
                .OrderBy(m => m.SequenceNumber).ToListAsync();
        }

        public async Task AdvanceRowVersionAsync()
        {
            await using var db = new SynTraceDbContext(Options, tenant);
            await db.Database.ExecuteSqlInterpolatedAsync(
                $"UPDATE Conversations SET RowVersion = X'0000000000000002' WHERE Id = {ChatId}");
        }

        public ValueTask DisposeAsync() => connection.DisposeAsync();
    }

    private sealed class TestTenant : ICurrentTenant { public string CompanyId => "company-a"; }
    private sealed class TestEmployee : ICurrentEmployee { public string EmployeeId => "owner"; }
    private sealed class TestAccess : IAssistantAccessContextProvider
    {
        public Task<AssistantAccessContext> GetForCurrentEmployeeAsync(string companyId, string employeeId, CancellationToken ct)
            => Task.FromResult(new AssistantAccessContext(new AssistantProjectScope(["SYNT"], []), "jira-owner", true));
    }

    private sealed class ControlledAi : IHttpClientFactory
    {
        private readonly System.Threading.Channels.Channel<AiCall> calls =
            System.Threading.Channels.Channel.CreateUnbounded<AiCall>();
        private readonly ConcurrentBag<AiCall> all = new();
        private int count;
        public int CallCount => Volatile.Read(ref count);
        public ConcurrentQueue<string> Deletes { get; } = new();
        public HttpClient CreateClient(string name) => new(new Handler(this));
        public Task<AiCall> NextAsync() => calls.Reader.ReadAsync().AsTask().WaitAsync(Deadline);
        public void ReleaseAll() { foreach (var call in all) call.Reply("cleanup"); }

        private sealed class Handler(ControlledAi owner) : HttpMessageHandler
        {
            protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
            {
                Check(request.Headers.GetValues("X-Internal-Api-Key").Single() == "test-key",
                    "Every AI request must be authenticated.");
                var path = request.RequestUri!.AbsolutePath;
                if (request.Method == HttpMethod.Delete)
                {
                    Check(path.StartsWith("/ask/", StringComparison.Ordinal), "Unexpected cancel endpoint.");
                    owner.Deletes.Enqueue(Uri.UnescapeDataString(path["/ask/".Length..]));
                    return new HttpResponseMessage(HttpStatusCode.NoContent);
                }
                Check(request.Method == HttpMethod.Post && path == "/ask", "Unexpected AI request.");
                using var json = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
                var body = json.RootElement;
                var call = new AiCall(
                    request.Headers.GetValues("X-Correlation-Id").Single(),
                    body.GetProperty("conversationId").GetString()!,
                    body.GetProperty("question").GetString()!,
                    body.GetProperty("addedTo").EnumerateArray().Select(x => x.GetString()!).ToArray(),
                    body.GetProperty("quotedExcerpts").EnumerateArray().Select(x => x.GetString()!).ToArray(),
                    body.GetProperty("history").GetArrayLength(), ct);
                owner.all.Add(call);
                Interlocked.Increment(ref owner.count);
                owner.calls.Writer.TryWrite(call);
                // Intentionally ignore ct here, modelling a provider that finishes late.
                return await call.Response.Task;
            }
        }
    }

    private sealed record AiCall(string Correlation, string ConversationId, string Question,
        string[] AddedTo, string[] QuotedExcerpts, int HistoryCount, CancellationToken Token)
    {
        public TaskCompletionSource<HttpResponseMessage> Response { get; } =
            new(TaskCreationOptions.RunContinuationsAsynchronously);
        public void Reply(string answer) => Complete(new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = JsonContent.Create(new AssistantAnswer("ok", answer, [], Correlation))
        });
        public void Fail(HttpStatusCode status) => Complete(new HttpResponseMessage(status));
        private void Complete(HttpResponseMessage message)
        {
            if (!Response.TrySetResult(message)) message.Dispose();
        }
    }
}
