using SynTrace.Application.DTOs.Responses;

namespace SynTrace.Application.Contracts;

public interface IConversationService
{
    Task<List<ConversationSummaryDTO>> GetConversationsAsync(CancellationToken cancellationToken);
    Task<List<ConversationMessageDTO>> GetMessagesAsync(string conversationId, CancellationToken cancellationToken);
    Task RenameConversationAsync(string conversationId, string title, CancellationToken cancellationToken);
    Task SetPinnedAsync(string conversationId, bool isPinned, CancellationToken cancellationToken);
    Task DeleteConversationAsync(string conversationId, CancellationToken cancellationToken);
}
