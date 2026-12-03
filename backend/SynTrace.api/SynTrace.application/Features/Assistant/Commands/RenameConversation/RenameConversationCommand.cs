using MediatR;

namespace SynTrace.Application.Features.Assistant.Commands.RenameConversation;

public sealed record RenameConversationCommand(string ConversationId, string Title) : IRequest;
