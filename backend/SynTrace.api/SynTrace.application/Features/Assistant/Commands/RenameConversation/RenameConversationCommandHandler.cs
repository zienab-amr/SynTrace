using MediatR;
using SynTrace.Application.Contracts;

namespace SynTrace.Application.Features.Assistant.Commands.RenameConversation;

public sealed class RenameConversationCommandHandler(IConversationService service)
    : IRequestHandler<RenameConversationCommand>
{
    public Task Handle(RenameConversationCommand request, CancellationToken ct) =>
        service.RenameConversationAsync(request.ConversationId, request.Title, ct);
}
