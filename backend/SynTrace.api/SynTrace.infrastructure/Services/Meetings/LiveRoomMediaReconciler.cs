using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Meetings;

// Recover missing room_finished webhooks and an interrupted host End request.
// SQL status remains the admission barrier; a provider outage is not proof of closure.
public sealed class LiveRoomMediaReconciler(SynTraceDbContext db, ILiveKitRoomClient media,
    EmployeePermissionReader permissions, ProjectIntegrationAccess projects, IOptions<LiveKitOptions> options)
{
    public async Task<Guid[]> PendingAsync(CancellationToken ct)
    {
        if (!options.Value.Enabled) return [];
        var cutoff = DateTime.UtcNow.AddSeconds(-30);
        return await db.MeetingRooms.IgnoreQueryFilters().AsNoTracking()
            .Where(x => (x.Status == MeetingRoomStatus.Active || x.Status == MeetingRoomStatus.Ending) &&
                (x.MediaLastCheckedAtUtc == null || x.MediaLastCheckedAtUtc <= cutoff))
            .OrderBy(x => x.MediaLastCheckedAtUtc).ThenBy(x => x.Id)
            .Select(x => x.Id).Take(24).ToArrayAsync(ct);
    }

    public async Task ReconcileAsync(Guid id, CancellationToken ct)
    {
        var room = await db.MeetingRooms.IgnoreQueryFilters().AsNoTracking().SingleOrDefaultAsync(x => x.Id == id, ct);
        if (room is null || room.Status is not (MeetingRoomStatus.Active or MeetingRoomStatus.Ending)) return;
        var now = DateTime.UtcNow;
        var cutoff = now.AddSeconds(-30);
        // Claim this check in SQL so replicas do not hammer the provider.
        var claimed = await Current(room).Where(x => x.Status == room.Status &&
            (x.MediaLastCheckedAtUtc == null || x.MediaLastCheckedAtUtc <= cutoff))
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.MediaLastCheckedAtUtc, now), ct);
        if (claimed != 1) return;

        if (room.Status == MeetingRoomStatus.Active)
        {
            var grants = await permissions.LoadAsync(room.CompanyId, room.HostEmployeeId, ct);
            var hostAllowed = grants is not null && grants.Allows(MeetingPermission.ManageLiveSessions) &&
                await projects.ReadProjectAsync(room.CompanyId, room.HostEmployeeId, room.ProjectId, ct) is not null;
            if (!hostAllowed)
            {
                // A suspended/deleted company, removed host or lost project
                // access must not leave an unmanageable media room running.
                var ending = await Current(room).Where(x => x.Status == MeetingRoomStatus.Active)
                    .ExecuteUpdateAsync(u => u.SetProperty(x => x.Status, MeetingRoomStatus.Ending)
                        .SetProperty(x => x.CaptureStopAtUtc, x => x.CaptureStopAtUtc ?? now), ct);
                if (ending != 1) return;
                room.Status = MeetingRoomStatus.Ending;
            }
        }

        var remote = await media.FindAsync(room.MediaRoomName, ct);
        var same = remote is not null && string.Equals(remote.Sid, room.MediaRoomSid, StringComparison.Ordinal);
        if (room.Status == MeetingRoomStatus.Active && same) return;
        if (room.Status == MeetingRoomStatus.Ending && same)
            await media.DeleteAsync(room.MediaRoomName, ct);

        // A successful list with no matching SID, or successful deletion, is
        // a confirmed closure of the original room. Do not delete a new SID.
        var ended = DateTime.UtcNow;
        await Current(room).Where(x => x.Status == MeetingRoomStatus.Active || x.Status == MeetingRoomStatus.Ending)
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.Status, MeetingRoomStatus.Ended)
                .SetProperty(x => x.EndedAtUtc, ended)
                .SetProperty(x => x.CaptureStopAtUtc, x => x.CaptureStopAtUtc ?? ended)
                .SetProperty(x => x.ProcessingStatus, x =>
                    x.ProcessingStatus == MeetingProcessingStatus.Running ||
                    x.ProcessingStatus == MeetingProcessingStatus.NotStarted
                        ? MeetingProcessingStatus.Finalizing : x.ProcessingStatus), ct);
    }

    private IQueryable<MeetingRoom> Current(MeetingRoom room) => db.MeetingRooms.IgnoreQueryFilters()
        .Where(x => x.Id == room.Id && x.CompanyId == room.CompanyId &&
            x.MediaRoomName == room.MediaRoomName && x.MediaRoomSid == room.MediaRoomSid);
}
