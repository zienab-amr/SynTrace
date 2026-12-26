using SynTrace.Infrastructure.Services.Meetings;

namespace SynTrace.Api.Health;

public sealed class MeetingOperationRecoveryHostedService(IServiceScopeFactory scopes,
    ILogger<MeetingOperationRecoveryHostedService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(15));
        try
        {
            while (await timer.WaitForNextTickAsync(stoppingToken))
            {
                try
                {
                    Guid[] ids;
                    await using (var scope = scopes.CreateAsyncScope())
                        ids = await scope.ServiceProvider.GetRequiredService<MeetingOperationRecovery>().PendingAsync(stoppingToken);
                    await Parallel.ForEachAsync(ids, new ParallelOptions
                    {
                        MaxDegreeOfParallelism = 2, CancellationToken = stoppingToken
                    }, async (id, ct) =>
                    {
                        try
                        {
                            await using var scope = scopes.CreateAsyncScope();
                            await scope.ServiceProvider.GetRequiredService<MeetingOperationRecovery>().RecoverAsync(id, ct);
                        }
                        catch (Exception ex) when (!ct.IsCancellationRequested)
                        {
                            logger.LogWarning("Meeting operation recovery failed ({ErrorType}).", ex.GetType().Name);
                        }
                    });
                }
                catch (Exception ex) when (!stoppingToken.IsCancellationRequested)
                {
                    logger.LogWarning("Meeting operation recovery scan failed ({ErrorType}).", ex.GetType().Name);
                }
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested) { }
    }
}
