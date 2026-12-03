using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;

namespace SynTrace.Application.Services;

/// <summary>Application-level read/delete use cases. AI orchestration lives in IAssistantConversationService.</summary>
public sealed class ConversationService(IConversationRepository repository, IUnitOfWork unitOfWork,
    ICurrentTenant tenant, ICurrentEmployee employee, IAssistantAccessContextProvider accessProvider) : IConversationService
{
    public async Task<List<ConversationSummaryDTO>> GetConversationsAsync(CancellationToken ct)
    {
        var conversations = await repository.GetEmployeeConversationsAsync(ct);
        var previews = await repository.GetEmployeeConversationPreviewsAsync(ct);
        var fingerprint = await CurrentFingerprintAsync(ct);
        return conversations.Select(c =>
        {
            var preview = previews.GetValueOrDefault(c.Id);
            var question = AssistantHistoryAuthorization.TryRead(preview?.QuestionMetadata, fingerprint, out _)
                ? preview?.Question : null;
            // A custom title may contain excerpts from protected source data.
            // Do not expose it after a scope change, or trust legacy stored titles.
            var canReadCustomTitle = fingerprint is not null &&
                string.Equals(c.TitleAuthorizationFingerprint, fingerprint, StringComparison.Ordinal);
            var title = canReadCustomTitle ? c.Title : string.IsNullOrEmpty(question) ? "Conversation" :
                question.Length > 100 ? question[..100] : question;
            var answer = AssistantHistoryAuthorization.TryRead(preview?.AnswerMetadata, fingerprint, out _)
                ? preview?.Answer : null;
            return new ConversationSummaryDTO(c.Id, title, c.CreatedAt, c.UpdatedAt, answer)
            {
                PinnedAt = c.PinnedAt
            };
        }).ToList();
    }

    public async Task<List<ConversationMessageDTO>> GetMessagesAsync(string conversationId, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(conversationId) ||
            await repository.GetConversationByIdAsync(conversationId, ct) is null)
            throw new RequestFailureException(404, "Conversation not found");

        var messages = await repository.GetConversationMessagesAsync(conversationId, ct);
        var fingerprint = await CurrentFingerprintAsync(ct);
        return messages.Select(m =>
        {
            var allowed = AssistantHistoryAuthorization.TryRead(m.LinksJson, fingerprint, out var links);
            var extras = AssistantHistoryAuthorization.ReadAnswerExtras(m.LinksJson, fingerprint);
            return new ConversationMessageDTO(m.ConversationMessageId,
                allowed ? m.Question : AssistantHistoryAuthorization.RestrictedText,
                allowed ? m.Answer : AssistantHistoryAuthorization.RestrictedText,
                m.Status, links, m.CreatedAt, m.SequenceNumber)
            {
                Choices = extras.Choices, Meeting = extras.Meeting
            };
        }).ToList();
    }

    public async Task RenameConversationAsync(string conversationId, string title, CancellationToken ct)
    {
        if (!Guid.TryParse(conversationId, out var id))
            throw new RequestFailureException(400, "A valid conversation ID is required.");
        conversationId = id.ToString("D");
        title = title?.Trim() ?? string.Empty;
        if (title.Length is < 1 or > 200 || title.Any(char.IsControl))
            throw new RequestFailureException(400, "Title must contain 1-200 characters without control characters.");

        if (await repository.GetConversationByIdAsync(conversationId, ct) is null)
            throw new RequestFailureException(404, "Conversation not found.");

        var fingerprint = await CurrentFingerprintAsync(ct);
        if (fingerprint is null)
            throw new RequestFailureException(403, "Conversation history access is restricted.");

        // The same fresh authority check and short serializable transaction used by
        // answer persistence also protects the new title's authorization metadata.
        var committed = await accessProvider.CommitIfCurrentAsync(tenant.CompanyId, employee.EmployeeId,
            fingerprint, async commitCt =>
            {
                if (!await repository.RenameConversationAsync(conversationId, title, fingerprint, commitCt))
                    throw new RequestFailureException(404, "Conversation not found.");
            }, ct);
        if (!committed)
            throw new RequestFailureException(403, "Authorization changed. Refresh and retry.");
    }

    public async Task SetPinnedAsync(string conversationId, bool isPinned, CancellationToken ct)
    {
        if (!Guid.TryParse(conversationId, out var id))
            throw new RequestFailureException(400, "A valid conversation ID is required.");

        // Pinning is owner-only metadata; it neither reveals nor changes protected
        // titles/messages. The repository revalidates ReadHistory in the write transaction.
        if (!await repository.SetPinnedAsync(id.ToString("D"), isPinned, ct))
            throw new RequestFailureException(404, "Conversation not found.");
    }

    public async Task DeleteConversationAsync(string conversationId, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(conversationId) ||
            !await repository.RemoveConversationAsync(conversationId, ct))
            throw new RequestFailureException(404, "Conversation not found");

        await unitOfWork.SaveChangesAsync(ct);
    }

    private async Task<string?> CurrentFingerprintAsync(CancellationToken ct)
    {
        var current = await accessProvider.GetForCurrentEmployeeAsync(
            tenant.CompanyId, employee.EmployeeId, ct);
        // A controller authorization check is only a request-start snapshot.
        // If the fresh access check denies the history grant, never expose content.
        if (current.Scope.FeatureAuthorization is not { } authorization ||
            !authorization.EffectivePermissions.Contains(PermissionKeys.Assistant.ReadHistory, StringComparer.Ordinal))
            return null;

        return AssistantHistoryAuthorization.Fingerprint(current);
    }
}
