using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Infrastructure.Messaging.RabbitMQ.Publishing;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Api.Health;

// Runs in the API only, after the compose migration job and RabbitMQ topology setup.
// A failed read, migration check or publish is retried; never substitute an empty list.
public sealed class CompaniesSnapshotHostedService(
    IServiceScopeFactory scopes, ILogger<CompaniesSnapshotHostedService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        while (!stoppingToken.IsCancellationRequested)
        {
            var delay = TimeSpan.FromMinutes(1);
            try
            {
                await using var scope = scopes.CreateAsyncScope();
                var db = scope.ServiceProvider.GetRequiredService<SynTraceDbContext>();
                var publisher = scope.ServiceProvider.GetRequiredService<CompanyLifecycleEvents>();
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stoppingToken);
                timeout.CancelAfter(TimeSpan.FromSeconds(60));
                var ct = timeout.Token;

                if (!db.Database.GetMigrations().Any() ||
                    (await db.Database.GetPendingMigrationsAsync(ct)).Any())
                    throw new InvalidOperationException("SQL migrations are not ready for a complete company snapshot.");

                // Serializable protects the full list against inserts/deletes while it
                // is captured and published. Capture time precedes the read so the
                // consumer can conservatively spare companies changed after the snapshot.
                await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
                var generatedAtUtc = DateTimeOffset.UtcNow;
                var companyIds = await db.Companies.IgnoreQueryFilters().AsNoTracking()
                    .OrderBy(company => company.CompanyId)
                    .Select(company => company.CompanyId)
                    .ToArrayAsync(ct);
                await publisher.PublishSnapshotAsync(companyIds, generatedAtUtc, ct);
                await tx.CommitAsync(ct);
                logger.LogInformation("Confirmed complete companies snapshot ({CompanyCount} companies).", companyIds.Length);
                delay = TimeSpan.FromDays(1);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
            catch (Exception error)
            {
                logger.LogWarning("Companies snapshot not confirmed ({ErrorType}); retrying in one minute.",
                    error.GetType().Name);
            }

            try { await Task.Delay(delay, stoppingToken); }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
        }
    }
}
