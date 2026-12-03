using MediatR;

namespace SynTrace.Application.Features.Assistant.Commands.SetConversationPinned;

public sealed record SetConversationPinnedCommand(string ConversationId, bool IsPinned) : IRequest;
