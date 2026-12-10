using Microsoft.Extensions.Diagnostics.HealthChecks;
using SynTrace.Infrastructure.Services.Notifications;

namespace SynTrace.Api.Health;

public sealed class PushConfigurationHealthCheck(IConfiguration config) : IHealthCheck
{
    public Task<HealthCheckResult> CheckHealthAsync(HealthCheckContext context, CancellationToken cancellationToken = default)
    {
        if (!config.GetValue<bool>("PushNotifications:Enabled"))
            return Task.FromResult(HealthCheckResult.Healthy("Push notifications are disabled."));
        return Task.FromResult(FcmPushSender.HasUsableCredential(config)
            ? HealthCheckResult.Healthy("Push credential configuration is valid.")
            : HealthCheckResult.Unhealthy("Push credential configuration is invalid."));
    }
}
