using System.Text.Json;
using SynTrace.Domain.Entities.Audit;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Authorization;

// Detailed authorization changes share the existing API audit table and transaction.
// The generic request audit remains separate: it records HTTP outcomes, not committed deltas.
internal static class AuthorizationAudit
{
    public static void StageDelta(SynTraceDbContext db, string companyId, string actorId,
        string operation, string targetType, string targetId,
        IEnumerable<string> before, IEnumerable<string> after, string? module = null,
        int statusCode = 200)
    {
        if (db.Database.CurrentTransaction is null)
            throw new InvalidOperationException("Authorization audit requires an active transaction.");

        var oldValues = before.ToHashSet(StringComparer.Ordinal);
        var newValues = after.ToHashSet(StringComparer.Ordinal);
        var added = newValues.Except(oldValues, StringComparer.Ordinal)
            .OrderBy(x => x, StringComparer.Ordinal).ToArray();
        var removed = oldValues.Except(newValues, StringComparer.Ordinal)
            .OrderBy(x => x, StringComparer.Ordinal).ToArray();

        if (added.Length == 0 && removed.Length == 0)
            return;

        db.Set<ApiAuditEntry>().Add(new ApiAuditEntry
        {
            CompanyId = companyId,
            EmployeeId = actorId,
            Operation = operation,
            StatusCode = statusCode,
            TargetType = targetType,
            TargetId = targetId,
            DetailsJson = JsonSerializer.Serialize(new { module, added, removed }),
            OccurredAtUtc = DateTimeOffset.UtcNow
        });
    }
}
