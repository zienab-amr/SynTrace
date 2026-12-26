using MediatR;
using SynTrace.Application.DTOs.Responses;

namespace SynTrace.Application.Features.Integrations.Jira.Commands.CompleteCompanyJiraConnection;

public sealed record CompleteCompanyJiraConnectionCommand(
    string PendingId,
    string CloudId, bool LinkPersonalAccount = false) : IRequest<PersonalLinkOutcome>;