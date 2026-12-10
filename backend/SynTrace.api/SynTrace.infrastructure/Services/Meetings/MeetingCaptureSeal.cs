using Microsoft.EntityFrameworkCore;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Meetings;

// Call inside the same serializable transaction that locked the room for
// capture completion. Once sealed, no new transcript segments are admitted.
internal static class MeetingCaptureSeal
{
    internal static async Task SealAsync(SynTraceDbContext db, MeetingRoom room, bool incomplete, CancellationToken ct)
    {
        if (room.CaptureSealedAtUtc is not null) return;
        var now = DateTime.UtcNow;
        room.CaptureSealedAtUtc = now;
        room.CaptureIncomplete = incomplete;
        if (room.ProcessingStatus == MeetingProcessingStatus.NotStarted)
            room.ProcessingStatus = MeetingProcessingStatus.Finalizing;
        var invites = await db.MeetingInvitations.IgnoreQueryFilters().Where(x =>
            x.CompanyId == room.CompanyId && x.MeetingRoomId == room.Id && x.RevokedAtUtc == null).ToListAsync(ct);
        foreach (var invite in invites) invite.RevokedAtUtc = now;
        await db.SaveChangesAsync(ct);
    }
}
