using System.Data;
using Microsoft.Data.SqlClient;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.Audit;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Entities.Notifications;
using SynTrace.Domain.Enums;
using SynTrace.Domain.Enums.Jira;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Platform;

// Called only by the separate platform operator authentication policy.
// Do not register this service behind a tenant role or permission.
public sealed class PlatformOrganizationService(SynTraceDbContext db)
{
    private const string InitialRevision = "initial";
    private IQueryable<Company> Companies => db.Companies.IgnoreQueryFilters();

    public async Task<PlatformOrganizationPageDTO> ListAsync(PlatformOrganizationQuery query, CancellationToken ct)
    {
        if (query.Offset < 0 || query.Offset > int.MaxValue - 100 || query.Limit is < 1 or > 100 ||
            query.Status is not (null or "active" or "suspended"))
            throw new RequestFailureException(400, "Invalid organization filter.");
        var companies = Companies.AsNoTracking();
        if (!string.IsNullOrWhiteSpace(query.Search))
        {
            var term = query.Search.Trim();
            companies = companies.Where(c => c.CompanyName.Contains(term) || c.CompanyId == term);
        }
        if (query.Status is not null)
            companies = companies.Where(c => (c.SuspendedAtUtc != null) == (query.Status == "suspended"));
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var count = await companies.CountAsync(ct);
        var items = await ReadAsync(companies.OrderBy(c => c.CompanyName).ThenBy(c => c.CompanyId)
            .Skip(query.Offset).Take(query.Limit), ct);
        await tx.CommitAsync(ct);
        var next = query.Offset + items.Count;
        return new(items, query.Offset, query.Limit, count, next < count && items.Count != 0 ? next : null);
    }

    public async Task<PlatformOrganizationDTO> DetailAsync(string companyId, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var result = (await ReadAsync(Companies.AsNoTracking().Where(c => c.CompanyId == companyId), ct))
            .SingleOrDefault() ?? throw new RequestFailureException(404, "Organization not found.");
        await tx.CommitAsync(ct);
        return result;
    }

    private async Task<List<PlatformOrganizationDTO>> ReadAsync(IQueryable<Company> query, CancellationToken ct)
    {
        var data = await query.Select(c => new
        {
            c.CompanyId, c.CompanyName, c.SuspendedAtUtc, c.LifecycleRevision,
            Employees = db.Employees.IgnoreQueryFilters().Count(e => e.CompanyId == c.CompanyId),
            Projects = db.Projects.IgnoreQueryFilters().Count(p => p.CompanyId == c.CompanyId),
            Jira = db.JiraConnections.Any(j => j.CompanyId == c.CompanyId && j.status &&
                j.JiraConnectionType == JiraConnectionType.Company),
            GitHub = db.Set<GitHubConnection>().Any(g => g.CompanyId == c.CompanyId && g.IsActive && !g.IsSuspended),
            JiraStatus = db.JiraConnections.Where(j => j.CompanyId == c.CompanyId && j.status &&
                j.JiraConnectionType == JiraConnectionType.Company).Select(j => (JiraSyncStatus?)j.SyncStatus).FirstOrDefault()
        }).ToListAsync(ct);
        return data.Select(c => new PlatformOrganizationDTO(c.CompanyId, c.CompanyName,
            c.SuspendedAtUtc is null ? "active" : "suspended", c.SuspendedAtUtc,
            c.LifecycleRevision?.ToString("N") ?? InitialRevision, c.Employees, c.Projects,
            c.Jira, c.GitHub, c.JiraStatus?.ToString())).ToList();
    }

    public async Task<PlatformOrganizationDTO> SetStatusAsync(string companyId, string operatorId,
        SetOrganizationStatusRequest request, CancellationToken ct)
    {
        var reason = request.Reason?.Trim();
        if (request.Status is not ("active" or "suspended") ||
            !string.Equals(request.ConfirmCompanyId, companyId, StringComparison.Ordinal) ||
            string.IsNullOrWhiteSpace(reason) || reason.Length > 500 || reason.Any(char.IsControl) ||
            (request.Revision != InitialRevision && !Guid.TryParseExact(request.Revision, "N", out _)))
            throw new RequestFailureException(400, "Valid status, revision, matching company ID and reason are required.");
        try
        {
            await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var company = await Companies.SingleOrDefaultAsync(c => c.CompanyId == companyId, ct)
                ?? throw new RequestFailureException(404, "Organization not found.");
            if (!string.Equals(company.CompanyId, companyId, StringComparison.Ordinal))
                throw new RequestFailureException(404, "Organization not found.");
            if (!string.Equals(company.LifecycleRevision?.ToString("N") ?? InitialRevision,
                request.Revision, StringComparison.Ordinal))
                throw new RequestFailureException(409, "Organization changed. Refresh and retry.");
            var suspend = request.Status == "suspended";
            if ((company.SuspendedAtUtc is not null) != suspend)
            {
                var now = DateTimeOffset.UtcNow;
                company.SuspendedAtUtc = suspend ? now : null;
                company.LifecycleRevision = Guid.NewGuid();

                if (suspend)
                {
                    // Invalidate every employee session permanently. Resuming does
                    // not revive previous JWTs, refresh tokens or device registrations.
                    var employeeIds = db.Employees.IgnoreQueryFilters().Where(e => e.CompanyId == companyId)
                        .Select(e => e.Id);
                    await db.Employees.IgnoreQueryFilters().Where(e => e.CompanyId == companyId)
                        .ExecuteUpdateAsync(s => s.SetProperty(e => e.SecurityStamp, Guid.NewGuid().ToString("N")), ct);
                    await db.RefreshTokens.Where(t => employeeIds.Contains(t.EmployeeId) && t.RevokedOn == null)
                        .ExecuteUpdateAsync(s => s.SetProperty(t => t.RevokedOn, (DateTime?)now.UtcDateTime)
                            .SetProperty(t => t.UpdatedOn, now.UtcDateTime), ct);
                    await db.Set<PushDevice>().Where(d => d.CompanyId == companyId)
                        .ExecuteUpdateAsync(s => s.SetProperty(d => d.Enabled, false)
                            .SetProperty(d => d.ProtectedToken, string.Empty), ct);
                }
                db.Set<PlatformAuditEntry>().Add(new PlatformAuditEntry
                {
                    Id = Guid.NewGuid(), CompanyId = companyId, OperatorId = operatorId,
                    Operation = suspend ? "organization.suspend" : "organization.resume",
                    Reason = reason, OccurredAtUtc = now
                });
                await db.SaveChangesAsync(ct);
            }
            var result = (await ReadAsync(Companies.AsNoTracking().Where(c => c.CompanyId == companyId), ct)).Single();
            await tx.CommitAsync(ct);
            return result;
        }
        catch (SqlException ex) when (ex.Number == 1205)
        {
            throw new RequestFailureException(409, "Organization changed. Refresh and retry.");
        }
        catch (DbUpdateException ex) when (ex.GetBaseException() is SqlException { Number: 1205 })
        {
            throw new RequestFailureException(409, "Organization changed. Refresh and retry.");
        }
    }

    public Task<List<PlatformAuditDTO>> AuditAsync(string? companyId, int offset, int limit, CancellationToken ct)
    {
        if (offset < 0 || limit is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid audit pagination.");
        return db.Set<PlatformAuditEntry>().AsNoTracking()
            .Where(a => companyId == null || a.CompanyId == companyId)
            .OrderByDescending(a => a.OccurredAtUtc).ThenBy(a => a.Id).Skip(offset).Take(limit)
            .Select(a => new PlatformAuditDTO(a.Id, a.CompanyId, a.OperatorId, a.Operation, a.Reason, a.OccurredAtUtc))
            .ToListAsync(ct);
    }
}
