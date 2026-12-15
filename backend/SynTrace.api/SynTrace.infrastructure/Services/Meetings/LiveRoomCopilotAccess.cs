using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Meetings;

// Only trusted identities from validated employee JWTs or server-side jobs.
public sealed class LiveRoomCopilotAccess(SynTraceDbContext db, EmployeePermissionReader permissions,
    ProjectIntegrationAccess projects)
{
    public async Task<MeetingRoom?> ResolveAsync(string companyId, string employeeId, Guid id, CancellationToken ct)
    {
        var room = await db.MeetingRooms.IgnoreQueryFilters().AsNoTracking()
            .SingleOrDefaultAsync(x => x.Id == id && x.CompanyId == companyId &&
                x.HostEmployeeId == employeeId, ct);
        if (room is null || room.CompanyId != companyId || room.HostEmployeeId != employeeId)
            return null;
        var grants = await permissions.LoadAsync(companyId, employeeId, ct);
        if (grants is null || !grants.Allows(MeetingPermission.ManageLiveSessions) ||
            !grants.Allows(MeetingPermission.UseAgent) || !grants.Allows(MeetingPermission.ReadApproved) ||
            await projects.ReadProjectAsync(companyId, employeeId, room.ProjectId, ct) is null)
            return null;
        return room;
    }
}
