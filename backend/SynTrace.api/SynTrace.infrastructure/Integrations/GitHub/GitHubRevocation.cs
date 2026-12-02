using Microsoft.EntityFrameworkCore;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Integrations.GitHub;

internal static class GitHubRevocation
{
    internal const string EventType = "github.repository.revoked";

    // Caller owns a serializable transaction and commits only after SaveChanges.
    // Binding ID is the immutable generation: never reactivate an old binding.
    internal static async Task RevokeAsync(SynTraceDbContext db,
        IQueryable<GitHubRepositoryBinding> bindings, CancellationToken ct)
    {
        var now = DateTime.UtcNow;
        foreach (var binding in await bindings.ToListAsync(ct))
        {
            binding.IsActive = false;
            binding.UpdatedAt = now;
            var sync = await db.Set<GitHubRepositorySync>().SingleOrDefaultAsync(x => x.BindingId == binding.Id, ct);
            if (sync is null)
            {
                sync = new GitHubRepositorySync { BindingId = binding.Id };
                db.Set<GitHubRepositorySync>().Add(sync);
            }
            if (sync.Revoked)
                continue; // Preserve an already queued tombstone, including its retry state.

            await db.Set<GitHubSyncedItem>().Where(x => x.BindingId == binding.Id).ExecuteDeleteAsync(ct);
            await db.Set<GitHubDataOutbox>().Where(x => x.BindingId == binding.Id).ExecuteDeleteAsync(ct);
            sync.Revoked = true;
            sync.Phase = "revoked";
            sync.CompletedVersion = sync.RequestedVersion;
            sync.LeaseToken = null;
            sync.LeaseUntilUtc = null;
            sync.TargetHeadSha = null;
            sync.LastIndexedHeadSha = null;
            sync.LastFailure = null;
            sync.ConsecutiveFailures = 0;
            db.Set<GitHubDataOutbox>().Add(new GitHubDataOutbox
            {
                BindingId = binding.Id, SourceVersion = ++sync.ProducedVersion,
                CompanyId = binding.CompanyId, ProjectId = binding.ProjectId,
                InstallationId = binding.InstallationId, RepositoryId = binding.RepositoryId,
                EventType = EventType, EntityId = binding.Id, PayloadJson = "{}", OccurredAtUtc = now
            });
        }
        await db.SaveChangesAsync(ct);
    }

    // Broker confirmation is not an acknowledgment from the AI graph consumer.
    internal static async Task<string?> StatusAsync(SynTraceDbContext db,
        IQueryable<GitHubRepositoryBinding> bindings, CancellationToken ct)
    {
        var inactive = bindings.Where(b => !b.IsActive);
        if (!await inactive.AnyAsync(ct)) return null;
        if (await inactive.AnyAsync(b => !db.Set<GitHubRepositorySync>().Any(s => s.BindingId == b.Id && s.Revoked), ct))
            return "local_cleanup_pending";
        if (await db.Set<GitHubDataOutbox>().AnyAsync(o => o.EventType == EventType &&
                inactive.Any(b => b.Id == o.BindingId), ct))
            return "notification_pending";
        return "notification_published";
    }
}
