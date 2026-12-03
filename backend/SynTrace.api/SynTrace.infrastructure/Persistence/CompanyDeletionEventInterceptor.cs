using System.Diagnostics;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Diagnostics;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Messaging.RabbitMQ.Publishing;

namespace SynTrace.Infrastructure.Persistence;

// A tracked Company deletion must publish successfully before EF executes SQL.
// There is deliberately no new public company-deletion API here. Future deletion
// flows must use Remove + SaveChangesAsync, not ExecuteDelete or raw SQL.
public sealed class CompanyDeletionEventInterceptor(CompanyLifecycleEvents events) : SaveChangesInterceptor
{
    private static string[] DeletedCompanies(DbContext? context)
    {
        if (context is null) return [];
        context.ChangeTracker.DetectChanges();
        return context.ChangeTracker.Entries<Company>()
            .Where(entry => entry.State == EntityState.Deleted)
            .Select(entry => entry.Entity.CompanyId).Distinct(StringComparer.Ordinal).ToArray();
    }

    public override InterceptionResult<int> SavingChanges(DbContextEventData eventData,
        InterceptionResult<int> result)
    {
        if (DeletedCompanies(eventData.Context).Length != 0)
            throw new InvalidOperationException("Company deletion requires SaveChangesAsync and confirmed event publication.");
        return result;
    }

    public override async ValueTask<InterceptionResult<int>> SavingChangesAsync(
        DbContextEventData eventData, InterceptionResult<int> result, CancellationToken cancellationToken = default)
    {
        if (result.HasResult) return result;
        var companyIds = DeletedCompanies(eventData.Context);
        if (companyIds.Length == 0) return result;
        // Do not permit batching multiple destructive external lifecycle events into
        // one SQL operation; a partially confirmed batch cannot be safely rolled back.
        if (companyIds.Length != 1)
            throw new InvalidOperationException("Delete one company at a time.");

        var correlationId = Activity.Current?.TraceId.ToString() ?? Guid.NewGuid().ToString("N");
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(30));
        // Publisher uses mandatory routing and publisher confirmations. Any failure
        // propagates; EF has not issued the deletion SQL at this point.
        await events.PublishDeletedAsync(companyIds[0], correlationId, timeout.Token);
        return result;
    }
}
