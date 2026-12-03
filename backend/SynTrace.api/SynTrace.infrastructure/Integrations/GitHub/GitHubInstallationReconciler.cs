using System.Data;
using System.Net;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Integrations.GitHub;

internal sealed class GitHubInstallationReconciler(SynTraceDbContext db, GitHubApiClient github)
{
    public async Task<bool> ReconcileAsync(GitHubConnection connection, CancellationToken ct)
    {
        GitHubInstallation? installation;
        try
        {
            installation = await github.GetInstallationAsync(connection.InstallationId, ct);
        }
        catch (GitHubApiException ex) when (ex.StatusCode == HttpStatusCode.NotFound)
        {
            installation = null;
        }

        var removed = installation is null || installation.Id != connection.InstallationId
            || installation.Account.Id != connection.GitHubAccountId;
        var suspended = !removed && installation!.SuspendedAt.HasValue;
        if (!removed && !suspended && !connection.IsSuspended)
            return true;

        var now = DateTime.UtcNow;
        await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        // Restrict the update to the same active tenant/installation. An old poll or delivery cannot
        // reactivate a disconnected installation or modify a replacement with a different ID.
        var changes = await db.Set<GitHubConnection>().IgnoreQueryFilters()
            .Where(c => c.CompanyId == connection.CompanyId && c.InstallationId == connection.InstallationId
                        && c.IsActive && c.UpdatedAt == connection.UpdatedAt)
            .ExecuteUpdateAsync(s => s.SetProperty(c => c.IsActive, !removed)
                .SetProperty(c => c.IsSuspended, suspended).SetProperty(c => c.UpdatedAt, now), ct);

        if (changes == 1 && (removed || suspended))
            await GitHubRevocation.RevokeAsync(db, db.Set<GitHubRepositoryBinding>().IgnoreQueryFilters()
                .Where(b => b.CompanyId == connection.CompanyId && b.InstallationId == connection.InstallationId && b.IsActive), ct);

        await transaction.CommitAsync(ct);
        if (changes == 0)
            return await db.Set<GitHubConnection>().AsNoTracking().AnyAsync(c =>
                c.CompanyId == connection.CompanyId && c.InstallationId == connection.InstallationId &&
                c.IsActive && !c.IsSuspended, ct);
        return !removed && !suspended;
    }

    public async Task ReconcileRepositoriesAsync(string companyId, long installationId, CancellationToken ct)
    {
        var connection = await db.Set<GitHubConnection>().AsNoTracking().SingleOrDefaultAsync(c =>
            c.CompanyId == companyId && c.InstallationId == installationId && c.IsActive && !c.IsSuspended, ct);
        if (connection is null) return;
        var connectionCheckStarted = DateTime.UtcNow;
        var token = await github.GetInstallationTokenAsync(installationId, null, ct);
        var granted = await github.ListRepositoriesAsync("/installation/repositories", token, ct);
        var allowedIds = granted.Where(r => r.Owner.Id == connection.GitHubAccountId).Select(r => r.Id).ToHashSet();
        if (connection.VerifiedRepositoryIdsJson is { } verified)
            allowedIds.IntersectWith(System.Text.Json.JsonSerializer.Deserialize<long[]>(verified) ?? []);
        var ids = allowedIds.ToArray();

        await using var transaction = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        // Do not apply a provider result to a connection reauthorized during the network call.
        if (await db.Set<GitHubConnection>().AnyAsync(c => c.CompanyId == companyId &&
                c.InstallationId == installationId && c.IsActive && !c.IsSuspended &&
                c.UpdatedAt == connection.UpdatedAt, ct))
        {
            await GitHubRevocation.RevokeAsync(db, db.Set<GitHubRepositoryBinding>()
                .Where(b => b.CompanyId == companyId && b.InstallationId == installationId &&
                    b.IsActive && b.CreatedAt <= connectionCheckStarted && !ids.Contains(b.RepositoryId)), ct);
        }
        await transaction.CommitAsync(ct);
    }

    public Task<List<GitHubConnection>> GetConnectionsAsync(CancellationToken ct)
        => db.Set<GitHubConnection>().IgnoreQueryFilters().AsNoTracking().Where(c => c.IsActive &&
            db.Companies.Any(org => org.CompanyId == c.CompanyId && org.SuspendedAtUtc == null)).ToListAsync(ct);
}

internal sealed class GitHubInstallationReconcileWorker(IServiceScopeFactory scopes, IOptions<GitHubSyncOptions> options,
    ILogger<GitHubInstallationReconcileWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!options.Value.Enabled)
            return;
        using var timer = new PeriodicTimer(TimeSpan.FromHours(options.Value.ReconcileHours));
        do
        {
            try
            {
                await using var scope = scopes.CreateAsyncScope();
                var reconciler = scope.ServiceProvider.GetRequiredService<GitHubInstallationReconciler>();
                foreach (var connection in await reconciler.GetConnectionsAsync(stoppingToken))
                {
                    try
                    {
                        if (await reconciler.ReconcileAsync(connection, stoppingToken))
                            await reconciler.ReconcileRepositoriesAsync(connection.CompanyId, connection.InstallationId, stoppingToken);
                    }
                    catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { throw; }
                    catch (Exception ex)
                    {
                        logger.LogWarning("GitHub installation {InstallationId} could not be checked ({ErrorType}).",
                            connection.InstallationId, ex.GetType().Name);
                    }
                }
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
            catch (Exception ex) { logger.LogWarning("GitHub installation reconciliation failed ({ErrorType}).", ex.GetType().Name); }
        } while (await timer.WaitForNextTickAsync(stoppingToken));
    }
}
