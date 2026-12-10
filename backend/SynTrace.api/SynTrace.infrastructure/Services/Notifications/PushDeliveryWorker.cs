using System.Data;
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
        var warned = false;
        while (await timer.WaitForNextTickAsync(ct))
        {
            try
            {
                if (!config.GetValue<bool>("PushNotifications:Enabled")) continue;
                if (!FcmPushSender.HasUsableCredential(config))
                {
                    if (!warned)
                        logger.LogWarning("Push delivery paused: Firebase credential missing, invalid or project mismatch.");
                    warned = true;
                    continue;
                }
                warned = false;
                await using var scope = scopes.CreateAsyncScope();
                var db = scope.ServiceProvider.GetRequiredService<SynTraceDbContext>();
                var now = DateTime.UtcNow;
                var jobs = db.Set<PushDelivery>();
                await jobs.Where(j => j.Outcome == null && j.CreatedAtUtc < now.AddDays(-1) &&
                    (j.LeaseUntilUtc == null || j.LeaseUntilUtc <= now))
                    .ExecuteUpdateAsync(s => s.SetProperty(j => j.Outcome, "expired"), ct);
                await jobs.Where(j => j.Outcome == null && j.Attempts >= 5 &&
                    (j.LeaseUntilUtc == null || j.LeaseUntilUtc <= now))
                    .ExecuteUpdateAsync(s => s.SetProperty(j => j.Outcome, "failed"), ct);
                var ids = await jobs.AsNoTracking().Where(j => j.Outcome == null && j.Attempts < 5 &&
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
        if (await jobs.Where(j => j.Id == id && j.Outcome == null && j.Attempts < 5 &&
            j.CreatedAtUtc >= now.AddDays(-1) && j.NextAttemptAtUtc <= now &&
            (j.LeaseUntilUtc == null || j.LeaseUntilUtc <= now))
            .ExecuteUpdateAsync(s => s.SetProperty(j => j.LeaseId, lease)
                .SetProperty(j => j.LeaseUntilUtc, (DateTime?)now.AddMinutes(2))
                .SetProperty(j => j.Attempts, j => j.Attempts + 1), ct) != 1) return;
        var job = await jobs.AsNoTracking().SingleOrDefaultAsync(j => j.Id == id &&
            j.LeaseId == lease && j.Outcome == null, ct);
        if (job is null) return;
        var device = await db.Set<PushDevice>().AsNoTracking().SingleOrDefaultAsync(d =>
            d.TokenHash == job.TokenHash && d.RegistrationId == job.RegistrationId && d.Enabled, ct);
        var result = new FcmPushSender.Result("skipped");
        if (device is not null)
        {
            try
            {
                if (await CanDispatchAsync(sp, job, device, lease, ct))
                {
                    var token = sp.GetRequiredService<IDataProtectionProvider>()
                        .CreateProtector(PushDeviceService.ProtectionPurpose).Unprotect(device.ProtectedToken);
                    using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
                    timeout.CancelAfter(TimeSpan.FromSeconds(25));
                    // OAuth credential acquisition may take time. Recheck
                    // the same device, job and live permissions after it.
                    result = await sender.SendAsync(token, timeout.Token,
                        tokenCt => CanDispatchAsync(sp, job, device, lease, tokenCt));
                }
            }
            catch (Exception ex) when (!ct.IsCancellationRequested)
            {
                logger.LogWarning("Push attempt failed ({ErrorType}).", ex.GetType().Name);
                result = new("retry");
            }
        }
        // A delayed UNREGISTERED response must not erase a later registration
        // or a device moved to another refresh session. Ciphertext is opaque
        // and must be compared using binary rather than database collation.
        await using var outcomeTx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        if (!await jobs.AnyAsync(j => j.Id == id && j.LeaseId == lease && j.Outcome == null, ct))
            return;
        if (result.Outcome == "unregistered" && device is not null)
            await db.Set<PushDevice>().Where(d => d.TokenHash == job.TokenHash &&
                d.RegistrationId == job.RegistrationId && d.Enabled &&
                d.CompanyId == device.CompanyId && d.EmployeeId == device.EmployeeId &&
                d.RefreshTokenId == device.RefreshTokenId && d.SessionVersion == device.SessionVersion &&
                EF.Functions.Collate(d.ProtectedToken, "Latin1_General_100_BIN2") == device.ProtectedToken)
                .ExecuteUpdateAsync(s => s.SetProperty(d => d.Enabled, false)
                    .SetProperty(d => d.ProtectedToken, string.Empty), ct);
        var retry = result.Outcome == "retry" && job.Attempts < 5;
        var backoff = TimeSpan.FromMinutes(Math.Pow(2, Math.Clamp(job.Attempts - 1, 0, 4)));
        if (result.RetryAfter is { } requested && requested > backoff) backoff = requested;
        if (backoff > TimeSpan.FromDays(1)) retry = false;
        await jobs.Where(j => j.Id == id && j.LeaseId == lease && j.Outcome == null)
            .ExecuteUpdateAsync(s => s.SetProperty(j => j.Outcome, retry ? null :
                result.Outcome == "retry" ? "failed" : result.Outcome)
                .SetProperty(j => j.NextAttemptAtUtc, retry ? DateTime.UtcNow.Add(backoff) : DateTime.UtcNow)
                .SetProperty(j => j.LeaseId, (string?)null).SetProperty(j => j.LeaseUntilUtc, (DateTime?)null), ct);
        await outcomeTx.CommitAsync(ct);
    }

    private static async Task<bool> CanDispatchAsync(IServiceProvider sp, PushDelivery job,
        PushDevice device, string lease, CancellationToken ct)
    {
        var db = sp.GetRequiredService<SynTraceDbContext>();
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var now = DateTime.UtcNow;
        if (!await db.Set<PushDelivery>().AsNoTracking().AnyAsync(j => j.Id == job.Id &&
                j.LeaseId == lease && j.LeaseUntilUtc > now && j.Outcome == null &&
                j.CreatedAtUtc >= now.AddDays(-1), ct) ||
            !await db.Set<PushDevice>().AsNoTracking().AnyAsync(d => d.TokenHash == device.TokenHash &&
                d.RegistrationId == device.RegistrationId && d.Enabled &&
                d.CompanyId == device.CompanyId && d.EmployeeId == device.EmployeeId &&
                d.RefreshTokenId == device.RefreshTokenId && d.SessionVersion == device.SessionVersion &&
                EF.Functions.Collate(d.ProtectedToken, "Latin1_General_100_BIN2") == device.ProtectedToken, ct) ||
            !await JwtSessionValidator.IsActiveAsync(db, new(device.CompanyId, device.EmployeeId,
                device.RefreshTokenId, device.SessionVersion), ct))
            return false;
        var visible = await sp.GetRequiredService<NotificationService>()
            .VisibleAsync(device.CompanyId, device.EmployeeId, ct);
        var allowed = visible is not null &&
            await visible.AnyAsync(n => n.Id == job.NotificationId && n.ReadAtUtc == null, ct);
        await tx.CommitAsync(ct);
        return allowed;
    }
}
