using SynTrace.Application.DTOs.Responses;

namespace SynTrace.Application.Contracts.Assistant;

public interface IAssistantConversationService
{
    Task<AssistantAskResponseDTO> AskAsync(
        string question, string? conversationId, string? editedMessageId,
        string? appendToMessageId, string? clientMessageId,
        IReadOnlyList<string>? quotedExcerpts, CancellationToken cancellationToken,
        string? transcript = null, string? meetingDate = null,
        Func<string, object, CancellationToken, Task>? stream = null);
}
