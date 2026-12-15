using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Integrations.GitHub;

public sealed class ProjectIntegrationAccess(SynTraceDbContext db, EmployeePermissionReader permissions)
{
    public async Task<bool> HasPermissionAsync(string companyId, string employeeId, string permission, CancellationToken ct) =>
        (await permissions.LoadAsync(companyId, employeeId, ct))?.Allows(permission) == true;

    public async Task<EffectivePermissionSnapshot> RequirePermissionAsync(string companyId, string employeeId,
        string permission, CancellationToken ct)
    {
        var snapshot = await permissions.LoadAsync(companyId, employeeId, ct);
        if (snapshot is null || !snapshot.Allows(permission))
            throw new RequestFailureException(403, "The required organization permission is missing.");
        return snapshot;
    }

    public Task<bool> CanAccessAllProjectsAsync(string companyId, string employeeId, CancellationToken ct) =>
        HasPermissionAsync(companyId, employeeId, PermissionKeys.Projects.AccessAll, ct);

    public async Task<Project?> ReadProjectAsync(
        string companyId, string employeeId, string projectId, CancellationToken ct)
    {
        var all = await CanAccessAllProjectsAsync(companyId, employeeId, ct);
        return await db.Projects.IgnoreQueryFilters().AsNoTracking()
            .Where(project => project.CompanyId == companyId && project.ProjectId == projectId)
            .Where(project => all || project.EmployeeProjects.Any(
                member => member.CompanyId == companyId && member.EmployeeId == employeeId))
            .SingleOrDefaultAsync(ct);
    }
}
