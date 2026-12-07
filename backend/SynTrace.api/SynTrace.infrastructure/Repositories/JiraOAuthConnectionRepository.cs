using System;
using System.Collections.Generic;
using System.Text;
using Microsoft.EntityFrameworkCore;
using SynTrace.Domain.Entities.Jira;
using SynTrace.Domain.Enums;
using SynTrace.Domain.Interfaces;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Repositories
{
    public class JiraOAuthConnectionRepository : IJiraOAuthConnectionRepository
    {
        private readonly SynTraceDbContext _context;
        public JiraOAuthConnectionRepository(SynTraceDbContext context)
        {
            _context = context;
        }
        public async Task CreateConnection(JiraConnection connection)
        {
            await _context.JiraConnections.AddAsync(connection);
            await _context.SaveChangesAsync();
        }

        public async Task DisconnectEmployeeAsync(string companyId, string employeeId, CancellationToken cancellationToken)
        {
            // No company-level disconnect, webhook removal, project deletion or data purge.
            await using var transaction = await _context.Database.BeginTransactionAsync(cancellationToken);
            var now = DateTime.UtcNow;
            await _context.OAuthStates
                .Where(x => x.CompanyId == companyId && x.EmployeeId == employeeId &&
                    x.Provider == IntegrationProvider.Jira && x.Purpose == OAuthStatePurpose.Employee &&
                    x.ConsumedAt == null)
                .ExecuteUpdateAsync(setters => setters.SetProperty(x => x.ConsumedAt, now), cancellationToken);

            await _context.JiraConnections
                .Where(x => x.CompanyId == companyId && x.ConnectedByEmployeeId == employeeId &&
                    x.JiraConnectionType == JiraConnectionType.Employee && x.status)
                .ExecuteUpdateAsync(setters => setters
                    .SetProperty(x => x.status, false)
                    .SetProperty(x => x.EncryptedAccessToken, string.Empty)
                    .SetProperty(x => x.EncryptedRefreshToken, (string?)null)
                    .SetProperty(x => x.UpdatedAt, now), cancellationToken);
            await transaction.CommitAsync(cancellationToken);
        }

        public async Task<bool> CheckConnection(string companyId)
        {
            var check = await _context.JiraConnections.AnyAsync(c => c.status && c.CompanyId == companyId && c.JiraConnectionType == Domain.Enums.JiraConnectionType.Company);
            return check;   
        }

        public async Task<bool> CheckEmployeeConnection(string companyId, string employeeId)
        {
            var check = await _context.JiraConnections.AnyAsync(c => c.status 
                                && c.CompanyId == companyId 
                                && c.JiraConnectionType == Domain.Enums.JiraConnectionType.Employee 
                                && c.ConnectedByEmployeeId == employeeId);
            return check;
        }

        public Task ResetAiImportAsync(string connectionId) =>
            _context.JiraConnections.Where(c => c.Id == connectionId)
                .ExecuteUpdateAsync(u => u.SetProperty(c => c.AiImportCompletedAt, (DateTime?)null));

        public async Task<JiraConnection?> GetActiveCompanyConnection(string companyId)
        {
            return await _context.JiraConnections
                .AsNoTracking()
                .SingleOrDefaultAsync(c =>
                    c.CompanyId == companyId &&
                    c.JiraConnectionType == JiraConnectionType.Company &&
                    c.status);
        }

        public async Task UpdateConnectionTokensAsync(
        string connectionId,
        string encryptedAccessToken,
        string? encryptedRefreshToken)
        {
            // Never repopulate a disconnected personal/company credential if
            // a refresh response races with a disconnect.
            var now = DateTime.UtcNow;
            var changed = await _context.JiraConnections.Where(c => c.Id == connectionId && c.status &&
                    c.EncryptedAccessToken != string.Empty)
                .ExecuteUpdateAsync(s => s.SetProperty(c => c.EncryptedAccessToken, encryptedAccessToken)
                    .SetProperty(c => c.EncryptedRefreshToken,
                        c => encryptedRefreshToken == null || encryptedRefreshToken == "" ? c.EncryptedRefreshToken : encryptedRefreshToken)
                    .SetProperty(c => c.UpdatedAt, now));
            if (changed != 1)
                throw new InvalidOperationException("Active Jira connection was not found.");
        }
    }
}
