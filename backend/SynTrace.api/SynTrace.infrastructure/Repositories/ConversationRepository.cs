using System.Data;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Exceptions;
using SynTrace.Infrastructure.Services.Authorization;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Repositories;

public sealed class ConversationRepository(
    SynTraceDbContext db, ICurrentEmployee employee, ICurrentTenant tenant,
    EmployeePermissionReader permissions) : IConversationRepository
{
    public Task AddConversationAsync(Conversation conversation, CancellationToken ct)
        => db.Conversations.AddAsync(conversation, ct).AsTask();

    // Deliberately tracked: a single DbContext holds the original RowVersion across an AI call.
    public Task<Conversation?> GetConversationByIdAsync(string conversationId, CancellationToken ct)
        => db.Conversations.FirstOrDefaultAsync(c =>
            c.Id == conversationId && c.CompanyId == tenant.CompanyId &&
            c.EmployeeId == employee.EmployeeId, ct);

    public Task<List<Conversation>> GetEmployeeConversationsAsync(CancellationToken ct)
        => db.Conversations.AsNoTracking()
            .Where(c => c.CompanyId == tenant.CompanyId && c.EmployeeId == employee.EmployeeId)
            .OrderByDescending(c => c.PinnedAt != null).ThenByDescending(c => c.PinnedAt)
            .ThenByDescending(c => c.UpdatedAt).ThenByDescending(c => c.Id)
            .ToListAsync(ct);

    public async Task<Dictionary<string, ConversationPreview>> GetEmployeeConversationPreviewsAsync(CancellationToken ct)
    {
        // Fetch only first question and latest answered turn, with matching metadata.
        var rows = await db.Conversations.AsNoTracking()
            .Where(c => c.CompanyId == tenant.CompanyId && c.EmployeeId == employee.EmployeeId)
            .Select(c => new
            {
                c.Id,
                First = c.Messages.OrderBy(m => m.SequenceNumber)
                    .Select(m => new { m.Question, m.LinksJson }).FirstOrDefault(),
                Last = c.Messages.Where(m => m.Status == "answered")
                    .OrderByDescending(m => m.SequenceNumber)
                    .Select(m => new { m.Answer, m.LinksJson }).FirstOrDefault()
            }).ToListAsync(ct);
        return rows.ToDictionary(r => r.Id, r => new ConversationPreview(
            r.First?.Question, r.First?.LinksJson, r.Last?.Answer, r.Last?.LinksJson));
    }

    private IQueryable<ConversationMessage> OwnedMessages(string conversationId) =>
        db.ConversationMessages.Where(m =>
            m.ConversationId == conversationId &&
            m.Conversation.CompanyId == tenant.CompanyId &&
            m.Conversation.EmployeeId == employee.EmployeeId);

    public Task<ConversationMessage?> GetMessageByClientMessageIdAsync(string clientMessageId, CancellationToken ct)
        => db.ConversationMessages
            .Where(m => m.ClientMessageId == clientMessageId &&
                m.Conversation.CompanyId == tenant.CompanyId &&
                m.Conversation.EmployeeId == employee.EmployeeId)
            .FirstOrDefaultAsync(ct);

    public Task<List<ConversationMessage>> GetConversationMessagesAsync(string conversationId, CancellationToken ct)
        => OwnedMessages(conversationId).AsNoTracking()
            .OrderBy(m => m.SequenceNumber).ToListAsync(ct);

    public async Task<List<ConversationMessage>> GetLastMessagesAsync(string conversationId, int count, CancellationToken ct)
    {
        var messages = await OwnedMessages(conversationId).AsNoTracking()
            .Where(m => m.Status == "answered")
            .OrderByDescending(m => m.SequenceNumber).Take(count).ToListAsync(ct);
        messages.Reverse();
        return messages;
    }

    public async Task<List<ConversationMessage>> GetLastMessagesBeforeSequenceAsync(
        string conversationId, long beforeSequence, int count, CancellationToken ct)
    {
        var messages = await OwnedMessages(conversationId).AsNoTracking()
            .Where(m => m.Status == "answered" && m.SequenceNumber < beforeSequence)
            .OrderByDescending(m => m.SequenceNumber).Take(count).ToListAsync(ct);
        messages.Reverse();
        return messages;
    }

    public Task<ConversationMessage?> GetMessageByIdAsync(string conversationId, string messageId, CancellationToken ct)
        => OwnedMessages(conversationId).AsNoTracking()
            .FirstOrDefaultAsync(m => m.ConversationMessageId == messageId, ct);

    // Tracked messages can be marked for deletion together with the new message in one SaveChanges.
    public Task<List<ConversationMessage>> GetMessagesFromSequenceAsync(
        string conversationId, long sequenceNumber, CancellationToken ct)
        => OwnedMessages(conversationId)
            .Where(m => m.SequenceNumber >= sequenceNumber).ToListAsync(ct);

    public async Task MarkBackgroundAsync(string messageId, string correlationId, string metadata, CancellationToken ct)
    {
        var changed = await db.ConversationMessages.Where(m =>
                m.ConversationMessageId == messageId && m.CorrelationId == correlationId &&
                m.Status == "pending" && m.Conversation.CompanyId == tenant.CompanyId &&
                m.Conversation.EmployeeId == employee.EmployeeId)
            .ExecuteUpdateAsync(u => u.SetProperty(m => m.LinksJson, metadata), ct);
        if (changed != 1)
            throw new SynTrace.Application.Exceptions.RequestFailureException(409, "Conversation changed during background handoff.");
    }

    public async Task MarkFailedIfPendingAsync(string messageId, string correlationId, CancellationToken ct)
    {
        await db.ConversationMessages.Where(m =>
                m.ConversationMessageId == messageId && m.CorrelationId == correlationId &&
                m.Status == "pending" && m.Conversation.CompanyId == tenant.CompanyId &&
                m.Conversation.EmployeeId == employee.EmployeeId &&
                (m.LinksJson == null || !m.LinksJson.Contains("\"BackgroundDeadlineUtc\"")))
            .ExecuteUpdateAsync(u => u.SetProperty(m => m.Status, "failed")
                .SetProperty(m => m.Answer, "The question could not be completed. Please ask again."), ct);
    }

    public async Task<bool> RefreshForCompletionAsync(Conversation conversation, ConversationMessage message,
        string correlationId, CancellationToken ct)
    {
        await db.Entry(conversation).ReloadAsync(ct);
        return db.Entry(conversation).State != EntityState.Detached &&
            conversation.CompanyId == tenant.CompanyId && conversation.EmployeeId == employee.EmployeeId &&
            await OwnedMessages(conversation.Id).AsNoTracking().AnyAsync(m =>
                m.ConversationMessageId == message.ConversationMessageId &&
                m.CorrelationId == correlationId && m.Status == "pending", ct);
    }

    public Task AddMessageAsync(ConversationMessage message, CancellationToken ct)
        => db.ConversationMessages.AddAsync(message, ct).AsTask();

    public void RemoveMessages(IEnumerable<ConversationMessage> messages)
        => db.ConversationMessages.RemoveRange(messages);

    // Change metadata only; never overwrite messages, sequence allocation, or activity timestamps.
    // The SQL rowversion still advances, fencing concurrent history edits.
    public async Task<bool> RenameConversationAsync(string conversationId, string title,
        string authorizationFingerprint, CancellationToken ct)
    {
        var changed = await db.Conversations.Where(c => c.Id == conversationId &&
                c.CompanyId == tenant.CompanyId && c.EmployeeId == employee.EmployeeId)
            .ExecuteUpdateAsync(u => u.SetProperty(c => c.Title, title)
                .SetProperty(c => c.TitleAuthorizationFingerprint, authorizationFingerprint), ct);
        return changed == 1;
    }

    public async Task<bool> SetPinnedAsync(string conversationId, bool isPinned, CancellationToken ct)
    {
        try
        {
            await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var companyId = tenant.CompanyId;
            var employeeId = employee.EmployeeId;
            var authority = await permissions.LoadAsync(companyId, employeeId, ct);
            if (authority is null || !authority.Allows(PermissionKeys.Assistant.ReadHistory))
                throw new RequestFailureException(403, "Conversation history access is restricted.");

            var owned = db.Conversations.Where(c => c.Id == conversationId &&
                c.CompanyId == companyId && c.EmployeeId == employeeId);
            if (!await owned.AnyAsync(ct))
                return false;

            // A repeated request changes neither PinnedAt nor the rowversion. Updates
            // touch only the pin column, preserving titles, messages and last activity.
            var needsChange = isPinned ? owned.Where(c => c.PinnedAt == null)
                : owned.Where(c => c.PinnedAt != null);
            DateTimeOffset? pinnedAt = isPinned ? DateTimeOffset.UtcNow : null;
            await needsChange.ExecuteUpdateAsync(u => u.SetProperty(c => c.PinnedAt, pinnedAt), ct);
            await tx.CommitAsync(ct);
            return true;
        }
        catch (SqlException ex) when (ex.Number == 1205)
        {
            throw new RequestFailureException(409, "The conversation changed. Refresh and retry.");
        }
        catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 })
        {
            throw new RequestFailureException(409, "The conversation changed. Refresh and retry.");
        }
    }

    public async Task<bool> RemoveConversationAsync(string conversationId, CancellationToken ct)
    {
        var conversation = await GetConversationByIdAsync(conversationId, ct);
        if (conversation is null) return false;
        db.Conversations.Remove(conversation);
        return true;
    }
}
