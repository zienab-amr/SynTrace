using System;
using System.Collections.Generic;
using System.Text;
using SynTrace.Domain.Entities.Jira;

namespace SynTrace.Domain.Interfaces
{
    public interface IJiraOAuthConnectionRepository
    {
        public Task CreateConnection(JiraConnection connection);
        Task DisconnectEmployeeAsync(string companyId, string employeeId, CancellationToken cancellationToken);
        public Task<bool> CheckConnection(string companyId);
        public Task<bool> CheckEmployeeConnection(string companyId, string employeeId);
        public Task<JiraConnection?> GetActiveCompanyConnection(string companyId);
        public Task ResetAiImportAsync(string connectionId);
        Task<bool> TryUpdateConnectionTokensAsync(JiraConnection expected, string encryptedAccessToken,
            string? encryptedRefreshToken, CancellationToken ct);

    }
}
