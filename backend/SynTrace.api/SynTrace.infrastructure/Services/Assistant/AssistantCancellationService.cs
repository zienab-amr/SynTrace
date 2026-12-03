using System.Data;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Application.Services;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Assistant;

/// <summary>
/// Cancel the currently active correlation of an owned turn. SQL is authoritative;
/// the local registry only accelerates interruption of the foreground HTTP call.
/// </summary>
public sealed class AssistantCancellationService(
    SynTraceDbContext db, ICurrentTenant tenant, ICurrentEmployee employee,
    EmployeePermissionReader permissions, PendingAssistantTurnStore pendingTurns,
    IAssistantClient assistant)
{
    public async Task<AssistantCancellationResponseDTO> CancelAsync(
        string id, string? conversationId, bool byClientMessageId, CancellationToken ct)
    {
        if (!Guid.TryParse(id, out var parsed) ||
            (conversationId is not null && !Guid.TryParse(conversationId, out _)))
            throw new RequestFailureException(400, "Valid message and conversation IDs are required.");
        id = parsed.ToString("D");
        if (conversationId is not null)
            conversationId = Guid.Parse(conversationId).ToString("D");

        var companyId = tenant.CompanyId;
        var employeeId = employee.EmployeeId;
        IQueryable<ConversationMessage> Owned() => db.ConversationMessages.AsNoTracking()
            .Where(m => m.Conversation.CompanyId == companyId && m.Conversation.EmployeeId == employeeId)
            .Where(m => byClientMessageId ? m.ClientMessageId == id : m.ConversationMessageId == id)
            .Where(m => conversationId == null || m.ConversationId == conversationId);

        // Resolve only the caller's own message, never a client-supplied AI correlation.
        // A request that has not persisted its pending row yet is not confirmed.
        var initial = await Owned().SingleOrDefaultAsync(ct)
            ?? throw new RequestFailureException(404, "Assistant request was not found.");
        var pending = initial.ClientMessageId is { } rootId
            ? pendingTurns.Find(companyId, employeeId, rootId) : null;
        ConversationMessage row;
        if (pending is not null)
            await pending.Gate.WaitAsync(ct);
        try
        {
            // The local gate is taken before the SQL transaction, in the same order as
            // append/handoff/foreground completion. The SQL write also fences the poller.
            try
            {
                await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
                var authority = await permissions.LoadAsync(companyId, employeeId, ct);
                if (authority is null || !authority.Allows(PermissionKeys.Assistant.Use))
                    throw new RequestFailureException(403, "Assistant access is restricted.");

                row = await Owned().SingleOrDefaultAsync(ct)
                    ?? throw new RequestFailureException(404, "Assistant request was not found.");

                if (row.Status is not ("pending" or "cancelled"))
                    throw new RequestFailureException(409, "The assistant request is no longer active.");

                if (row.Status == "pending")
                {
                    var changed = await Owned().Where(m => m.ConversationMessageId == row.ConversationMessageId &&
                            m.Status == "pending" && m.CorrelationId == row.CorrelationId)
                        .ExecuteUpdateAsync(u => u.SetProperty(m => m.Status, "cancelled")
                            .SetProperty(m => m.Answer, string.Empty), ct);
                    if (changed != 1)
                        throw new RequestFailureException(409, "The assistant request changed. Refresh and retry.");

                    // Advance the conversation RowVersion as well. An edited turn holding
                    // the old version must not replace history after cancellation wins.
                    var updated = await db.Conversations.Where(c => c.Id == row.ConversationId &&
                            c.CompanyId == companyId && c.EmployeeId == employeeId)
                        .ExecuteUpdateAsync(u => u.SetProperty(c => c.UpdatedAt, DateTime.UtcNow), ct);
                    if (updated != 1)
                        throw new RequestFailureException(409, "The conversation changed. Refresh and retry.");
                }
                await tx.CommitAsync(ct);
            }
            catch (SqlException ex) when (ex.Number == 1205)
            {
                throw new RequestFailureException(409, "The assistant request changed. Refresh and retry.");
            }
            catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 })
            {
                throw new RequestFailureException(409, "The assistant request changed. Refresh and retry.");
            }

            // SQL committed first, so cancellation can never leave the turn answered
            // merely because an in-flight provider finishes later.
            if (pending is not null &&
                string.Equals(pending.CorrelationId, row.CorrelationId, StringComparison.Ordinal))
            {
                pending.Cancelled = true;
                pending.Completed = true;
                pendingTurns.Discard(pending);
                pending.ActiveCancellation.Cancel();
            }
        }
        finally { pending?.Gate.Release(); }

        // Do not hold a SQL transaction or the per-turn gate over a network call.
        // Retry of an already-cancelled row safely re-sends the same correlation.
        // Use the client's bounded timeout even if the caller disconnects after commit.
        var acknowledged = !string.IsNullOrWhiteSpace(row.CorrelationId) &&
            await assistant.CancelAsync(row.CorrelationId, CancellationToken.None);

        return new AssistantCancellationResponseDTO(row.ConversationId, row.ConversationMessageId,
            row.ClientMessageId, "cancelled", acknowledged);
    }
}
