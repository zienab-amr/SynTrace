using SynTrace.Infrastructure.Services.Meetings;

namespace SynTrace.Api.Health;

public sealed class LiveRoomMediaRecoveryHostedService(IServiceScopeFactory scopes,
    ILogger<LiveRoomMediaRecoveryHostedService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(10));
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try
                {
                    Guid[] ids;
                    await using (var scope = scopes.CreateAsyncScope())
                        ids = await scope.ServiceProvider.GetRequiredService<LiveRoomMediaReconciler>()
                            .PendingAsync(stoppingToken);
                    await Parallel.ForEachAsync(ids, new ParallelOptions
                    {
                        MaxDegreeOfParallelism = 3, CancellationToken = stoppingToken
                    }, async (id, ct) =>
                    {
                        try
                        {
                            await using var scope = scopes.CreateAsyncScope();
                            await scope.ServiceProvider.GetRequiredService<LiveRoomMediaReconciler>().ReconcileAsync(id, ct);
                        }
                        catch (Exception ex) when (!ct.IsCancellationRequested)
                        {
                            logger.LogWarning("Live meeting media check failed ({ErrorType}).", ex.GetType().Name);
                        }
                    });
                }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
                {
                    logger.LogWarning("Live meeting media recovery scan failed ({ErrorType}).", ex.GetType().Name);
                }
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
    }
}
