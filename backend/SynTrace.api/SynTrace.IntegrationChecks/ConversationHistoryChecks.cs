using System.Security.Claims;
using System.Text.Json;
using Microsoft.AspNetCore.Http;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Exceptions;
using SynTrace.Application.Features.Assistant.Commands.AskAssistant;
using SynTrace.Application.Features.Assistant.Commands.DeleteConversation;
using SynTrace.Application.Features.Assistant.Queries.GetConversationMessages;
using SynTrace.Application.Features.Assistant.Queries.GetConversations;
using SynTrace.Application.Services;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.ExternalServices;
using SynTrace.Infrastructure.Persistence;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Repositories;

// SYNT-893: exercise real relational persistence, claim-backed actor resolution,
// CQRS handlers and response DTOs. No external AI or production database is needed.
internal static class ConversationHistoryChecks
{
    public static async Task RunAsync()
    {
        await using var connection = new SqliteConnection("Data Source=:memory:");
        await connection.OpenAsync();
        var options = new DbContextOptionsBuilder<SynTraceDbContext>().UseSqlite(connection).Options;
        var ownChat = Guid.NewGuid().ToString();
        var peerChat = Guid.NewGuid().ToString();
        var foreignChat = Guid.NewGuid().ToString();
        var firstId = Guid.NewGuid().ToString();
        var editId = Guid.NewGuid().ToString();
        var peerMessageId = Guid.NewGuid().ToString();
        var foreignMessageId = Guid.NewGuid().ToString();
        var peerClientId = Guid.NewGuid().ToString();
        var foreignClientId = Guid.NewGuid().ToString();
        var now = DateTime.UtcNow;

        await using (var seed = new SynTraceDbContext(options))
        {
            await seed.Database.EnsureCreatedAsync();
            seed.Companies.AddRange(
                new Company { CompanyId = "company-a", CompanyName = "A" },
                new Company { CompanyId = "company-b", CompanyName = "B" });
            seed.Employees.AddRange(Member("owner", "company-a"), Member("peer", "company-a"),
                Member("foreign", "company-b"));
            await seed.SaveChangesAsync();

            // SQLite cannot generate SQL Server rowversion. Seed a non-null token explicitly;
            // the production model remains unchanged. SQL Server race tests are separate.
            await SeedChat(seed, ownChat, "company-a", "owner", 5, now);
            await SeedChat(seed, peerChat, "company-a", "peer", 2, now);
            await SeedChat(seed, foreignChat, "company-b", "foreign", 2, now);
            seed.ConversationMessages.AddRange(
                Message(ownChat, firstId, 1, "answered", "first answer", "SYNT-1"),
                Message(ownChat, editId, 2, "answered", "latest answered preview", "SYNT-2"),
                Message(ownChat, Guid.NewGuid().ToString(), 3, "pending", ""),
                Message(ownChat, Guid.NewGuid().ToString(), 4, "failed", ""),
                Message(peerChat, peerMessageId, 1, "answered", "peer secret", clientId: peerClientId),
                Message(foreignChat, foreignMessageId, 1, "answered", "foreign secret", clientId: foreignClientId));
            await seed.SaveChangesAsync();
        }

        // The current identity must come from authenticated claims, not a request body.
        var noEmployee = Claims("company-a", null);
        var noTenant = Claims(null, "owner");
        ExpectUnauthorized(() => { _ = new CurrentEmployee(noEmployee).EmployeeId; });
        ExpectUnauthorized(() => { _ = new CurrentTenant(noTenant).CompanyId; });

        var accessor = Claims("company-a", "owner");
        var tenant = new CurrentTenant(accessor);
        var employee = new CurrentEmployee(accessor);
        await using (var db = new SynTraceDbContext(options, tenant))
        {
            var repo = new ConversationRepository(db, employee, tenant);
            var unit = new UnitOfWork(db);
            var service = new ConversationService(repo, unit);
            var list = new GetConversationsQueryHandler(service);
            var messages = new GetConversationMessagesQueryHandler(service);
            var delete = new DeleteConversationCommandHandler(service);
            var ai = new TestAssistant();
            var ask = new AskAssistantCommandHandler(new AssistantConversationService(
                repo, unit, tenant, employee, new TestAccess(), ai, new PendingAssistantTurnStore()));

            var summaries = await list.Handle(new GetConversationsQuery(), default);
            Check(summaries.Count == 1 && summaries[0].Id == ownChat &&
                summaries[0].Preview == "latest answered preview", "List and preview must belong to the current employee; preview ignores pending/failed rows.");
            var ownMessages = await messages.Handle(new GetConversationMessagesQuery(ownChat), default);
            Check(ownMessages.Select(x => x.SequenceNumber).SequenceEqual(new long[] { 1, 2, 3, 4 }),
                "History must preserve message order, including pending and failed messages.");
            Check(ownMessages[0].Id == firstId && ownMessages[0].Links.Single().Key == "SYNT-1" &&
                ownMessages[0].Links.Single().Url == "https://jira.example.test/browse/SYNT-1",
                "History must retain stable IDs and source links.");

            foreach (var other in new[] { peerChat, foreignChat, Guid.NewGuid().ToString() })
            {
                await ExpectNotFound(() => messages.Handle(new GetConversationMessagesQuery(other), default));
                await ExpectNotFound(() => delete.Handle(new DeleteConversationCommand(other), default));
                await ExpectNotFound(() => ask.Handle(new AskAssistantCommand("unauthorized", other), default));
                Check((await repo.GetConversationMessagesAsync(other, default)).Count == 0 &&
                    (await repo.GetMessagesFromSequenceAsync(other, 1, default)).Count == 0 &&
                    (await repo.GetLastMessagesAsync(other, 10, default)).Count == 0 &&
                    (await repo.GetLastMessagesBeforeSequenceAsync(other, 10, 10, default)).Count == 0,
                    "All message repository paths must enforce both company and employee ownership.");
            }
            foreach (var foreignId in new[] { peerMessageId, foreignMessageId })
                await ExpectNotFound(() => ask.Handle(new AskAssistantCommand("bad edit", ownChat, foreignId), default));
            Check(await repo.GetMessageByClientMessageIdAsync(peerClientId, default) is null &&
                await repo.GetMessageByClientMessageIdAsync(foreignClientId, default) is null &&
                ai.Calls == 0, "Foreign messages/edits must be rejected before calling AI.");

            var result = await ask.Handle(new AskAssistantCommand("edited question", ownChat, editId), default);
            Check(result.ConversationId == ownChat && result.MessageId != editId && result.Answer == "replacement answer" &&
                result.Links.Single().Key == "SYNT-3" && ai.Calls == 1,
                "Successful edit must return the replacement message ID, answer and source links.");
            Check(ai.History.Count == 1 && ai.History[0].Answer == "first answer",
                "Editing must send only the answered prefix before the edited message.");
            var edited = await messages.Handle(new GetConversationMessagesQuery(ownChat), default);
            Check(edited.Count == 2 && edited[0].Id == firstId && edited[1].Id == result.MessageId &&
                edited[1].SequenceNumber == 5 && edited[1].Status == "answered",
                "Successful edit must atomically replace the old suffix without deleting the prefix.");
            var newSummaries = await list.Handle(new GetConversationsQuery(), default);
            Check(newSummaries.Single().Preview == "replacement answer", "Preview must reflect the new answered turn.");

            await delete.Handle(new DeleteConversationCommand(ownChat), default);
            Check((await list.Handle(new GetConversationsQuery(), default)).Count == 0, "Owner deletion must remove the conversation.");
            await ExpectNotFound(() => messages.Handle(new GetConversationMessagesQuery(ownChat), default));
        }

        await using var verify = new SynTraceDbContext(options);
        Check(!await verify.ConversationMessages.AnyAsync(x => x.ConversationId == ownChat),
            "Deleting an owned conversation must cascade to its messages.");
        Check(await verify.Conversations.IgnoreQueryFilters().CountAsync() == 2 &&
            await verify.ConversationMessages.AnyAsync(x => x.ConversationMessageId == peerMessageId) &&
            await verify.ConversationMessages.AnyAsync(x => x.ConversationMessageId == foreignMessageId),
            "Unauthorized operations must not mutate another employee's or tenant's history.");
    }

    private static async Task SeedChat(SynTraceDbContext db, string id, string company, string employee, long next, DateTime now)
    {
        await db.Database.ExecuteSqlInterpolatedAsync($"""
            INSERT INTO Conversations (Id, CompanyId, EmployeeId, Title, NextSequenceNumber, RowVersion, CreatedAt, UpdatedAt)
            VALUES ({id}, {company}, {employee}, {"test chat"}, {next}, X'0000000000000001', {now}, {now})
            """);
    }

    private static Employee Member(string id, string company) => new()
    {
        Id = id, UserName = id, CompanyId = company, FirstName = "Same", LastName = "Name"
    };

    private static ConversationMessage Message(string chat, string id, long sequence, string status,
        string answer, string? key = null, string? clientId = null) => new()
    {
        ConversationId = chat, ConversationMessageId = id, ClientMessageId = clientId ?? Guid.NewGuid().ToString(),
        Question = "question " + sequence, Answer = answer, SequenceNumber = sequence, Status = status,
        LinksJson = key is null ? null : JsonSerializer.Serialize(new[] { new AssistantLink(key, "https://jira.example.test/browse/" + key) })
    };

    private static HttpContextAccessor Claims(string? company, string? employee)
    {
        var claims = new List<Claim>();
        if (company is not null) claims.Add(new Claim("CompanyId", company));
        if (employee is not null) claims.Add(new Claim(ClaimTypes.NameIdentifier, employee));
        return new HttpContextAccessor { HttpContext = new DefaultHttpContext
        {
            User = new ClaimsPrincipal(new ClaimsIdentity(claims, "test"))
        }};
    }

    private static async Task ExpectNotFound(Func<Task> action)
    {
        try { await action(); }
        catch (RequestFailureException ex) when (ex.StatusCode == 404) { return; }
        throw new InvalidOperationException("Expected a non-disclosing 404 for unowned history.");
    }

    private static void ExpectUnauthorized(Action action)
    {
        try { action(); }
        catch (UnauthorizedAccessException) { return; }
        throw new InvalidOperationException("Missing authenticated identity claim must not be accepted.");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    private sealed class TestAccess : IAssistantAccessContextProvider
    {
        public Task<AssistantAccessContext> GetForCurrentEmployeeAsync(string companyId, string employeeId, CancellationToken ct)
        {
            Check(companyId == "company-a" && employeeId == "owner", "Assistant identity must come from claims.");
            return Task.FromResult(new AssistantAccessContext(new AssistantProjectScope(["SYNT"], []), "jira-owner", true));
        }
    }

    private sealed class TestAssistant : IAssistantClient
    {
        public int Calls { get; private set; }
        public IReadOnlyList<AssistantHistoryTurn> History { get; private set; } = [];
        public Task<AssistantResult> AskAsync(string question, string companyId, string employeeId,
            AssistantProjectScope scope, string correlationId, string? jiraAccountId, string conversationId,
            IReadOnlyList<AssistantHistoryTurn> history, IReadOnlyList<string> addedTo, IReadOnlyList<string> quotedExcerpts,
            bool clearAiMemory, CancellationToken cancellationToken, string? transcript = null, string? meetingDate = null)
        {
            Calls++;
            History = history;
            Check(question == "edited question" && companyId == "company-a" && employeeId == "owner" &&
                jiraAccountId == "jira-owner", "AI receives the authenticated identity and edited question.");
            return Task.FromResult(new AssistantResult(new AssistantAnswer("ok", "replacement answer",
                [new AssistantLink("SYNT-3", "https://jira.example.test/browse/SYNT-3")], correlationId), AssistantFailure.None));
        }
        public Task CancelAsync(string correlationId, CancellationToken cancellationToken) => Task.CompletedTask;
    }
}
