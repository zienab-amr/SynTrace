using MediatR;
using SynTrace.Application.Contracts;

namespace SynTrace.Application.Features.Assistant.Commands.SetConversationPinned;

public sealed class SetConversationPinnedCommandHandler(IConversationService service)
    : IRequestHandler<SetConversationPinnedCommand>
{
    public Task Handle(SetConversationPinnedCommand request, CancellationToken ct) =>
        service.SetPinnedAsync(request.ConversationId, request.IsPinned, ct);
}
