using SynTrace.Infrastructure.Services.Meetings;

namespace SynTrace.Api.Health;

public sealed class LiveRoomFinalizationHostedService(IServiceScopeFactory scopes,
    ILogger<LiveRoomFinalizationHostedService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(5));
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try
                {
                    Guid[] ids;
                    await using (var scope = scopes.CreateAsyncScope())
                        ids = await scope.ServiceProvider.GetRequiredService<LiveRoomFinalizationProcessor>().PendingAsync(stoppingToken);
                    await Parallel.ForEachAsync(ids, new ParallelOptions
                    {
                        MaxDegreeOfParallelism = 2, CancellationToken = stoppingToken
                    }, async (id, ct) =>
                    {
                        try
                        {
                            await using var scope = scopes.CreateAsyncScope();
                            await scope.ServiceProvider.GetRequiredService<LiveRoomFinalizationProcessor>().ProcessAsync(id, ct);
                        }
                        catch (Exception ex) when (!ct.IsCancellationRequested)
                        {
                            logger.LogWarning("Live meeting finalization failed ({ErrorType}).", ex.GetType().Name);
                        }
                    });
                }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
                {
                    logger.LogWarning("Live meeting finalization scan failed ({ErrorType}).", ex.GetType().Name);
                }
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
    }
}
