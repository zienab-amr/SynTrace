using Microsoft.EntityFrameworkCore;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Meetings;

internal static class MeetingOperationProtocol
{
    internal static string? Key(Guid? operation, string stage) =>
        operation is Guid id ? $"{id:N}-{stage}" : null;

    // The start result is known before the apply phase is persisted. A crash
    // between this write and sending the request is ambiguous, not success.
    internal static async Task AdvanceAsync(SynTraceDbContext db, MeetingRoom room, string session,
        Guid? operation, CancellationToken ct)
    {
        if (operation is null) return;
        var updated = await db.MeetingRooms.IgnoreQueryFilters().Where(x =>
            x.Id == room.Id && x.CompanyId == room.CompanyId && x.AiSessionId == session &&
            x.AiAnalysisInFlight && x.AiOperationId == operation && x.AiOperationStage == "start")
            .ExecuteUpdateAsync(u => u.SetProperty(x => x.AiOperationStage, "apply")
                .SetProperty(x => x.AiLastAttemptAtUtc, DateTime.UtcNow), ct);
        if (updated != 1) throw new InvalidOperationException("Meeting operation claim changed.");
    }
}
