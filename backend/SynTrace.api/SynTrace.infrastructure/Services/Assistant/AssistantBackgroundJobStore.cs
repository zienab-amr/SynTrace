using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Notifications;

namespace SynTrace.Infrastructure.Services.Assistant;

// Only the server-side poller uses this store. All identity values originate in SQL,
// and writes are conditional on the same owned pending message and correlation.
public sealed class AssistantBackgroundJobStore(
    SynTraceDbContext db, AssistantAccessContextProvider access, NotificationPublisher notifications)
{
    public sealed record Job(string CompanyId, string EmployeeId, string ConversationId,
        string MessageId, string CorrelationId, string Metadata,
        AssistantHistoryAuthorization.BackgroundTurn Background);
    public sealed record Completion(string Status);

    private IQueryable<SynTrace.Domain.Entities.ConversationMessage> Owned(Job job) =>
        db.ConversationMessages.IgnoreQueryFilters().Where(m =>
            m.ConversationMessageId == job.MessageId && m.ConversationId == job.ConversationId &&
            m.CorrelationId == job.CorrelationId && m.Status == "pending" &&
            m.LinksJson == job.Metadata &&
            m.Conversation.CompanyId == job.CompanyId && m.Conversation.EmployeeId == job.EmployeeId);

    public async Task<Job[]> ListAsync(CancellationToken ct)
    {
        var rows = await db.ConversationMessages.IgnoreQueryFilters().AsNoTracking()
            .Where(m => m.Status == "pending" && m.CorrelationId != null &&
                m.LinksJson != null && m.LinksJson.Contains("\"BackgroundDeadlineUtc\""))
            .OrderBy(m => m.CreatedAt)
            .Select(m => new { m.Conversation.CompanyId, m.Conversation.EmployeeId,
                m.ConversationId, m.ConversationMessageId, m.CorrelationId, m.LinksJson })
            .ToArrayAsync(ct);

        return rows.Select(row => (row, background: AssistantHistoryAuthorization.ReadBackground(row.LinksJson)))
            .Where(x => x.background is not null)
            .Select(x => new Job(x.row.CompanyId, x.row.EmployeeId, x.row.ConversationId,
                x.row.ConversationMessageId, x.row.CorrelationId!, x.row.LinksJson!, x.background!))
            .ToArray();
    }

    public enum PollAdmission { NotCurrent, Restricted, Expired, Ready }

    // A durable background turn belongs to the employee rather than a browser
    // session. Revalidate its exact pending correlation and authorized context
    // before polling the remote job. Never hold database locks over HTTP.
    public async Task<PollAdmission> CheckPollAdmissionAsync(Job job, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        if (!await Owned(job).AsNoTracking().AnyAsync(ct))
            return PollAdmission.NotCurrent;

        if (DateTime.UtcNow >= job.Background.DeadlineUtc)
            return PollAdmission.Expired;

        var current = await access.ReadTrustedScopeAsync(job.CompanyId, job.EmployeeId, ct);
        var admitted = string.Equals(AssistantHistoryAuthorization.Fingerprint(current),
            job.Background.AuthorizationFingerprint, StringComparison.Ordinal);
        var result = !admitted ? PollAdmission.Restricted :
            DateTime.UtcNow >= job.Background.DeadlineUtc ? PollAdmission.Expired : PollAdmission.Ready;
        await tx.CommitAsync(ct);
        return result;
    }

    public async Task<Completion?> CompleteAsync(Job job, AssistantAnswer? answer, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var row = await Owned(job).AsNoTracking()
            .Select(m => new { m.SequenceNumber }).SingleOrDefaultAsync(ct);
        if (row is null) return null;

        var successful = false;
        if (answer is not null && DateTime.UtcNow < job.Background.DeadlineUtc)
        {
            var current = await access.ReadTrustedScopeAsync(job.CompanyId, job.EmployeeId, ct);
            successful = string.Equals(AssistantHistoryAuthorization.Fingerprint(current),
                job.Background.AuthorizationFingerprint, StringComparison.Ordinal) &&
                DateTime.UtcNow < job.Background.DeadlineUtc;
            if (successful)
                answer = await access.ResolveCitationsAsync(job.CompanyId, current.Scope, answer, ct);
            successful = successful && DateTime.UtcNow < job.Background.DeadlineUtc;
        }
        // An edit must not erase independent questions sent while it was working.
        // Fail the edit if the conversation has advanced; preserve the old history.
        if (successful && job.Background.EditedSequenceNumber is { } edit)
        {
            var messages = db.ConversationMessages.IgnoreQueryFilters().Where(m =>
                m.ConversationId == job.ConversationId && m.Conversation.CompanyId == job.CompanyId &&
                m.Conversation.EmployeeId == job.EmployeeId);
            if (await messages.AnyAsync(m => m.SequenceNumber > row.SequenceNumber, ct) ||
                !await messages.AnyAsync(m => m.SequenceNumber == edit && m.Status == "answered", ct))
                successful = false;
            else
                await messages.Where(m => m.SequenceNumber >= edit &&
                    m.SequenceNumber < row.SequenceNumber).ExecuteDeleteAsync(ct);
        }

        var status = successful ? "answered" : "failed";
        var text = successful ? answer!.Answer : "The question could not be completed. Please ask again.";
        var metadata = successful
            ? AssistantHistoryAuthorization.StoreAnswer(job.Background.AuthorizationFingerprint, answer!)
            : AssistantHistoryAuthorization.Store(job.Background.AuthorizationFingerprint, []);
        var changed = await Owned(job).ExecuteUpdateAsync(u => u
            .SetProperty(m => m.Status, status)
            .SetProperty(m => m.Answer, text)
            .SetProperty(m => m.LinksJson, metadata), ct);
        if (changed != 1) return null;

        await db.Conversations.IgnoreQueryFilters().Where(c => c.Id == job.ConversationId &&
            c.CompanyId == job.CompanyId && c.EmployeeId == job.EmployeeId)
            .ExecuteUpdateAsync(u => u.SetProperty(c => c.UpdatedAt, DateTime.UtcNow), ct);
        if (successful)
        {
            await notifications.AssistantCompletedAsync(job.CompanyId, job.EmployeeId, job.CorrelationId, ct);
            await db.SaveChangesAsync(ct);
        }
        await tx.CommitAsync(ct);
        return new Completion(status);
    }
}
