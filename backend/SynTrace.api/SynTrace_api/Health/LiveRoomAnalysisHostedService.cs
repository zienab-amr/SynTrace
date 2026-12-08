using SynTrace.Infrastructure.Services.Meetings;

namespace SynTrace.Api.Health;

public sealed class LiveRoomAnalysisHostedService(IServiceScopeFactory scopes,
    ILogger<LiveRoomAnalysisHostedService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(3));
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try
                {
                    Guid[] ids;
                    await using (var scope = scopes.CreateAsyncScope())
                        ids = await scope.ServiceProvider.GetRequiredService<LiveRoomAnalysisProcessor>()
                            .PendingAsync(stoppingToken);
                    await Parallel.ForEachAsync(ids,
                        new ParallelOptions { MaxDegreeOfParallelism = 3, CancellationToken = stoppingToken },
                        async (id, ct) =>
                        {
                            try
                            {
                                await using var scope = scopes.CreateAsyncScope();
                                await scope.ServiceProvider.GetRequiredService<LiveRoomAnalysisProcessor>().ProcessAsync(id, ct);
                            }
                            catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
                            catch (Exception ex)
                            {
                                logger.LogWarning("Live meeting processing failed ({ErrorType}).", ex.GetType().Name);
                            }
                        });
                }
                catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { break; }
                catch (Exception ex)
                {
                    logger.LogWarning("Live meeting polling failed ({ErrorType}).", ex.GetType().Name);
                }
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
    }
}
