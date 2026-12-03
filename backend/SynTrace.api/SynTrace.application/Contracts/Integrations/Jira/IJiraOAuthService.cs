using SynTrace.Domain.Enums;
using System;
using System.Collections.Generic;
using System.Text;
using SynTrace.Application.DTOs.Responses;

namespace SynTrace.Application.Contracts.Integrations.Jira
{
    public interface IJiraOAuthService
    {
        public Task<string> ConnectJira(ClientPlatform platform = ClientPlatform.Flutter);
        public Task<JiraOAuthCallbackResponse> CallBack(
            string code,
            string state,
            CancellationToken cancellationToken
        );

        public Task<IReadOnlyList<JiraSiteOptionResponse>> GetPendingCompanyJiraSites(
            string pendingId
        );

        public Task<PersonalLinkOutcome> CompleteCompanyJiraConnection(
            string pendingId,
            string cloudId,
            CancellationToken cancellationToken,
            bool linkPersonalAccount = false
        ); public Task<string> ConnectEmployeeJira(ClientPlatform platform = ClientPlatform.Flutter);
        Task DisconnectEmployeeJiraAsync(CancellationToken cancellationToken);
    }
}
