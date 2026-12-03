using Microsoft.AspNetCore.DataProtection;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using SynTrace.Domain.Entities.Notifications;
using SynTrace.Infrastructure.Identity;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Notifications;

public sealed class PushDeliveryWorker(IServiceScopeFactory scopes, IConfiguration config,
    FcmPushSender sender, ILogger<PushDeliveryWorker> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(5));
        while (await timer.WaitForNextTickAsync(ct))
        {
            try
            {
                if (!FcmPushSender.IsConfigured(config)) continue;
                await using var scope = scopes.CreateAsyncScope();
                var db = scope.ServiceProvider.GetRequiredService<SynTraceDbContext>();
                var now = DateTime.UtcNow;
                var jobs = db.Set<PushDelivery>();
                await jobs.Where(j => j.Outcome == null && j.CreatedAtUtc < now.AddDays(-1))
                    .ExecuteUpdateAsync(s => s.SetProperty(j => j.Outcome, "expired"), ct);
                var ids = await jobs.AsNoTracking().Where(j => j.Outcome == null &&
                    j.NextAttemptAtUtc <= now && (j.LeaseUntilUtc == null || j.LeaseUntilUtc <= now))
                    .OrderBy(j => j.NextAttemptAtUtc).Select(j => j.Id).Take(20).ToArrayAsync(ct);
                foreach (var id in ids)
                {
                    await using var itemScope = scopes.CreateAsyncScope();
                    await ProcessAsync(itemScope.ServiceProvider, id, ct);
                }
            }
            catch (Exception ex) when (!ct.IsCancellationRequested)
            { logger.LogWarning("Push worker paused ({ErrorType}).", ex.GetType().Name); }
        }
    }

    private async Task ProcessAsync(IServiceProvider sp, string id, CancellationToken ct)
    {
        var db = sp.GetRequiredService<SynTraceDbContext>();
        var jobs = db.Set<PushDelivery>();
        var now = DateTime.UtcNow;
        var lease = Guid.NewGuid().ToString("N");
        if (await jobs.Where(j => j.Id == id && j.Outcome == null && j.NextAttemptAtUtc <= now &&
            (j.LeaseUntilUtc == null || j.LeaseUntilUtc <= now))
            .ExecuteUpdateAsync(s => s.SetProperty(j => j.LeaseId, lease)
                .SetProperty(j => j.LeaseUntilUtc, (DateTime?)now.AddMinutes(2))
                .SetProperty(j => j.Attempts, j => j.Attempts + 1), ct) != 1) return;
        var job = await jobs.AsNoTracking().SingleAsync(j => j.Id == id, ct);
        var device = await db.Set<PushDevice>().AsNoTracking().SingleOrDefaultAsync(d =>
            d.TokenHash == job.TokenHash && d.RegistrationId == job.RegistrationId && d.Enabled, ct);
        var result = new FcmPushSender.Result("skipped");
        if (device is not null)
        {
            try
            {
                var stamp = await db.Employees.AsNoTracking().Where(e => e.CompanyId == device.CompanyId &&
                    e.Id == device.EmployeeId).Select(e => e.SecurityStamp).SingleOrDefaultAsync(ct);
                var valid = !string.IsNullOrEmpty(stamp) && JwtSessionValidator.Version(stamp) == device.SessionVersion &&
                    await db.RefreshTokens.AnyAsync(t => t.Id == device.RefreshTokenId &&
                        t.EmployeeId == device.EmployeeId && t.RevokedOn == null && t.ExpiredDate > DateTime.UtcNow, ct);
                var notifications = sp.GetRequiredService<NotificationService>();
                var visible = valid ? await notifications.VisibleAsync(device.CompanyId, device.EmployeeId, ct) : null;
                if (visible is not null && await visible.AnyAsync(n => n.Id == job.NotificationId && n.ReadAtUtc == null, ct))
                {
                    var token = sp.GetRequiredService<IDataProtectionProvider>()
                        .CreateProtector(PushDeviceService.ProtectionPurpose).Unprotect(device.ProtectedToken);
                    using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
                    timeout.CancelAfter(TimeSpan.FromSeconds(25));
                    result = await sender.SendAsync(token, timeout.Token);
                }
            }
            catch (Exception ex) when (!ct.IsCancellationRequested)
            {
                logger.LogWarning("Push attempt failed ({ErrorType}).", ex.GetType().Name);
                result = new("retry");
            }
        }
        if (result.Outcome == "unregistered" && device is not null)
            await db.Set<PushDevice>().Where(d => d.TokenHash == job.TokenHash &&
                d.RegistrationId == job.RegistrationId)
                .ExecuteUpdateAsync(s => s.SetProperty(d => d.Enabled, false)
                    .SetProperty(d => d.ProtectedToken, string.Empty), ct);
        var retry = result.Outcome == "retry" && job.Attempts < 5;
        var backoff = TimeSpan.FromMinutes(Math.Pow(2, Math.Clamp(job.Attempts - 1, 0, 4)));
        if (result.RetryAfter is { } requested && requested > backoff) backoff = requested;
        if (backoff > TimeSpan.FromDays(1)) retry = false;
        await jobs.Where(j => j.Id == id && j.LeaseId == lease)
            .ExecuteUpdateAsync(s => s.SetProperty(j => j.Outcome, retry ? null :
                result.Outcome == "retry" ? "failed" : result.Outcome)
                .SetProperty(j => j.NextAttemptAtUtc, retry ? DateTime.UtcNow.Add(backoff) : DateTime.UtcNow)
                .SetProperty(j => j.LeaseId, (string?)null).SetProperty(j => j.LeaseUntilUtc, (DateTime?)null), ct);
    }
}
