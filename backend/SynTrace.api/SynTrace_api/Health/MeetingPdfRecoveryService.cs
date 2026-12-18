using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Assistant;

namespace SynTrace.Api.Health;

// Background work has no employee context. Only rows explicitly marked by the
// authorized gateway are eligible. Never infer absence from a 404 or a timeout.
public sealed class MeetingPdfRecoveryService(
    IServiceScopeFactory scopes, IHttpClientFactory clients,
    IOptions<AiServiceOptions> options, ILogger<MeetingPdfRecoveryService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        var ai = options.Value;
        if (!ai.EnableMeetingContract || string.IsNullOrWhiteSpace(ai.ApiKey) ||
            string.IsNullOrWhiteSpace(ai.BaseUrl)) return;
        using var timer = new PeriodicTimer(TimeSpan.FromMinutes(1));
        while (await timer.WaitForNextTickAsync(ct))
        {
            try
            {
                await using var scope = scopes.CreateAsyncScope();
                using var client = clients.CreateClient(AssistantClient.HttpClientName);
                client.Timeout = TimeSpan.FromSeconds(8);
                await ReconcileAsync(scope.ServiceProvider.GetRequiredService<SynTraceDbContext>(),
                    client, ai, DateTime.UtcNow, ct);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested) { break; }
            catch (Exception ex)
            {
                logger.LogWarning("PDF reconciliation deferred ({ErrorType})", ex.GetType().Name);
            }
        }
    }

    public static async Task ReconcileAsync(SynTraceDbContext db, HttpClient client,
        AiServiceOptions ai, DateTime now, CancellationToken ct)
    {
        var pending = db.Set<MeetingOriginalPdf>().IgnoreQueryFilters().AsNoTracking();
        var batch = await pending.Where(x => x.CheckAfterUtc <= now)
            .OrderBy(x => x.CheckAfterUtc).ThenBy(x => x.SourceId)
            .Select(x => new { x.CompanyId, x.ProjectKey, x.SourceId, x.CheckAfterUtc, x.MissingOnce })
            .Take(20).ToListAsync(ct);
        foreach (var row in batch)
        {
            var target = pending.Where(x => x.CompanyId == row.CompanyId &&
                x.ProjectKey == row.ProjectKey && x.SourceId == row.SourceId);
            var next = now.AddMinutes(10);
            // Compare-and-swap prevents simultaneous workers counting the same observation twice.
            if (await target.Where(x => x.CheckAfterUtc == row.CheckAfterUtc)
                .ExecuteUpdateAsync(s => s.SetProperty(x => x.CheckAfterUtc, next), ct) != 1) continue;
            var claimed = target.Where(x => x.CheckAfterUtc == next && x.MissingOnce == row.MissingOnce);
            var path = $"/internal/meeting-pdf/{row.SourceId:D}/presence?companyId=" +
                Uri.EscapeDataString(row.CompanyId) + "&projectKey=" + Uri.EscapeDataString(row.ProjectKey);
            using var request = new HttpRequestMessage(HttpMethod.Get, ai.BaseUrl.TrimEnd('/') + path);
            request.Headers.Add("X-Internal-Api-Key", ai.ApiKey);
            Presence? result;
            try
            {
                using var response = await client.SendAsync(request, ct);
                if (response.StatusCode != System.Net.HttpStatusCode.OK ||
                    response.Content.Headers.ContentType?.MediaType != "application/json") continue;
                result = await response.Content.ReadFromJsonAsync<Presence>(ct);
            }
            catch (Exception ex) when (!ct.IsCancellationRequested &&
                ex is HttpRequestException or OperationCanceledException or JsonException or IOException)
            {
                // A single failed probe must not starve the rest of the batch.
                continue;
            }
            if (result?.Present is null || result.CompanyId != row.CompanyId ||
                result.ProjectKey != row.ProjectKey || result.SourceId != row.SourceId) continue;
            if (result.Present.Value)
                await claimed.ExecuteUpdateAsync(s => s.SetProperty(x => x.CheckAfterUtc, (DateTime?)null)
                    .SetProperty(x => x.MissingOnce, false), ct);
            else if (!row.MissingOnce)
                await claimed.ExecuteUpdateAsync(s => s.SetProperty(x => x.MissingOnce, true), ct);
            else
                await claimed.ExecuteDeleteAsync(ct);
        }
    }

    private sealed record Presence(string CompanyId, string ProjectKey, Guid SourceId, bool? Present);
}
