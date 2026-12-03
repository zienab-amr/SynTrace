using Microsoft.AspNetCore.SignalR;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Infrastructure.Services.Assistant;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Api.Realtime;

public sealed class AssistantBackgroundNotifier(IServiceScopeFactory scopes,
    IHubContext<ProjectStatusHub> hub, ILogger<AssistantBackgroundNotifier> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(5));
        while (await timer.WaitForNextTickAsync(ct))
        {
            try
            {
                await using var scan = scopes.CreateAsyncScope();
                var store = scan.ServiceProvider.GetRequiredService<AssistantBackgroundJobStore>();
                var jobs = await store.ListAsync(ct);
                await Parallel.ForEachAsync(jobs, new ParallelOptions
                {
                    MaxDegreeOfParallelism = 8, CancellationToken = ct
                }, async (job, token) =>
                {
                    try { await ProcessAsync(job, token); }
                    catch (Exception e) when (!token.IsCancellationRequested)
                    { logger.LogWarning("Assistant background polling failed ({ErrorType}).", e.GetType().Name); }
                });
            }
            catch (Exception e) when (!ct.IsCancellationRequested)
            { logger.LogWarning("Assistant background scan failed ({ErrorType}).", e.GetType().Name); }
        }
    }

    private async Task ProcessAsync(AssistantBackgroundJobStore.Job job, CancellationToken ct)
    {
        await using var scope = scopes.CreateAsyncScope();
        var store = scope.ServiceProvider.GetRequiredService<AssistantBackgroundJobStore>();
        var client = scope.ServiceProvider.GetRequiredService<IAssistantClient>();
        var result = DateTime.UtcNow >= job.Background.DeadlineUtc
            ? new AssistantResult(null, AssistantFailure.Unavailable)
            : await client.PollAsync(job.CorrelationId, job.CompanyId, job.EmployeeId, ct);

        if (DateTime.UtcNow < job.Background.DeadlineUtc &&
            (result.IsWorking || result.Failure == AssistantFailure.Retryable))
            return;

        var completion = await store.CompleteAsync(job,
            result.Failure == AssistantFailure.None ? result.Answer : null, ct);
        if (completion is null) return;
        // IDs only, never the answer. Clients must retrieve the protected history
        // endpoint; re-check the current history grant before even sending the hint.
        var permissions = scope.ServiceProvider.GetRequiredService<EmployeePermissionReader>();
        if (!await permissions.CanReadAssistantHistoryAsync(job.CompanyId, job.EmployeeId, ct)) return;
        await hub.Clients.Group(ProjectStatusHub.AssistantGroup(job.CompanyId, job.EmployeeId))
            .SendAsync("assistantAnswerReady", new
            {
                conversationId = job.ConversationId, messageId = job.MessageId, status = completion.Status
            }, ct);
    }
}
