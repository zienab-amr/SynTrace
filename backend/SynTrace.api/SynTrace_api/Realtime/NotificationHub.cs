using System.Collections.Concurrent;
using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;
using SynTrace.Infrastructure.Services.Notifications;

namespace SynTrace.Api.Realtime;

[Authorize]
public sealed class NotificationHub(NotificationSubscriptions subscriptions, NotificationService notifications) : Hub
{
    public const string Path = "/hubs/notifications";
    public override async Task OnConnectedAsync()
    {
        var company = Context.User?.FindFirstValue("CompanyId");
        var employee = Context.User?.FindFirstValue(ClaimTypes.NameIdentifier);
        if (company is null || employee is null ||
            await notifications.ReadHintAsync(company, employee, Context.ConnectionAborted) is not { } hint ||
            !subscriptions.TryAdd(Context.ConnectionId, company, employee, hint))
        {
            Context.Abort();
            return;
        }
        await base.OnConnectedAsync();
    }
    public override Task OnDisconnectedAsync(Exception? exception)
    {
        subscriptions.Remove(Context.ConnectionId);
        return base.OnDisconnectedAsync(exception);
    }
}

public sealed class NotificationSubscriptions
{
    public sealed record Watch(string Connection, string Company, string Employee, string Hint);
    private readonly ConcurrentDictionary<string, Watch> _watches = new(StringComparer.Ordinal);
    private readonly object _gate = new();
    public bool TryAdd(string connection, string company, string employee, string hint)
    {
        lock (_gate)
        {
            if (_watches.Count >= 500 || _watches.Values.Count(w =>
                w.Company == company && w.Employee == employee) >= 5) return false;
            return _watches.TryAdd(connection, new(connection, company, employee, hint));
        }
    }
    public Watch[] Snapshot() => _watches.Values.ToArray();
    public void Remove(string id) => _watches.TryRemove(id, out _);
    public bool Update(Watch old, string hint) =>
        _watches.TryUpdate(old.Connection, old with { Hint = hint }, old);
}

public sealed class NotificationNotifier(NotificationSubscriptions subscriptions, IServiceScopeFactory scopes,
    IHubContext<NotificationHub> hub, ILogger<NotificationNotifier> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(5));
        while (await timer.WaitForNextTickAsync(ct))
        {
            foreach (var group in subscriptions.Snapshot().GroupBy(w => (w.Company, w.Employee)))
            {
                try
                {
                    await using var scope = scopes.CreateAsyncScope();
                    var service = scope.ServiceProvider.GetRequiredService<NotificationService>();
                    var hint = await service.ReadHintAsync(group.Key.Company, group.Key.Employee, ct);
                    foreach (var watch in group)
                    {
                        if (hint is null) { subscriptions.Remove(watch.Connection); continue; }
                        if (hint == watch.Hint) continue;
                        // This is only an invalidation signal. The client must use
                        // the permission-checked API to fetch all actual content.
                        await hub.Clients.Client(watch.Connection).SendAsync("notificationsChanged", ct);
                        subscriptions.Update(watch, hint);
                    }
                }
                catch (Exception ex) when (!ct.IsCancellationRequested)
                {
                    logger.LogWarning("Notification hint failed ({ErrorType}).", ex.GetType().Name);
                }
            }
        }
    }
}
