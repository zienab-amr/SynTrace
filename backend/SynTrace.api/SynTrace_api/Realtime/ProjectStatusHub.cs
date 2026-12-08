using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;
using Microsoft.EntityFrameworkCore;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;
using SynTrace.Infrastructure.Identity;

namespace SynTrace.Api.Realtime;

[Authorize]
public sealed class ProjectStatusHub(ProjectStatusSubscriptions subscriptions, ProjectIntegrationAccess access,
    EmployeePermissionReader permissions, SynTraceDbContext db, MeetingRoomSubscriptions meetingSubscriptions,
    SynTrace.Infrastructure.Services.Meetings.LiveRoomCopilotAccess meetingAccess) : Hub
{
    public const string Path = "/hubs/project-status";

    public override async Task OnConnectedAsync()
    {
        var identity = JwtSessionValidator.ReadIdentity(Context.User);
        if (identity is null || !await JwtSessionValidator.IsActiveAsync(db, identity, Context.ConnectionAborted) ||
            !subscriptions.TryConnect(Context.ConnectionId, identity))
        {
            Context.Abort();
            return;
        }
        await base.OnConnectedAsync();
    }

    public async Task WatchProject(string projectId)
    {
        var identity = JwtSessionValidator.ReadIdentity(Context.User);
        if (identity is null || !await JwtSessionValidator.IsActiveAsync(db, identity, Context.ConnectionAborted) ||
            string.IsNullOrWhiteSpace(projectId) || projectId.Length > 450
            || !await permissions.CanReadProjectStatusAsync(identity.CompanyId, identity.EmployeeId, Context.ConnectionAborted)
            || await access.ReadProjectAsync(identity.CompanyId, identity.EmployeeId, projectId, Context.ConnectionAborted) is null)
            throw new HubException("Project is unavailable.");

        if (!subscriptions.TryWatch(Context.ConnectionId, identity, projectId))
            throw new HubException("Project subscription limit reached.");
    }

    public async Task WatchMeeting(Guid meetingId)
    {
        var identity = JwtSessionValidator.ReadIdentity(Context.User);
        if (identity is null || !subscriptions.IsConnected(Context.ConnectionId, identity) ||
            !await JwtSessionValidator.IsActiveAsync(db, identity, Context.ConnectionAborted) ||
            await meetingAccess.ResolveAsync(identity.CompanyId, identity.EmployeeId, meetingId, Context.ConnectionAborted) is null)
            throw new HubException("Meeting copilot is unavailable.");
        meetingSubscriptions.WatchMeeting(Context.ConnectionId, identity, meetingId);
    }

    public void UnwatchMeeting(Guid meetingId) => meetingSubscriptions.Remove(Context.ConnectionId, meetingId);

    public void UnwatchProject(string projectId) => subscriptions.Remove(Context.ConnectionId, projectId);

    public override Task OnDisconnectedAsync(Exception? exception)
    {
        subscriptions.RemoveConnection(Context.ConnectionId);
        meetingSubscriptions.RemoveConnection(Context.ConnectionId);
        return base.OnDisconnectedAsync(exception);
    }
}

public sealed class ProjectStatusSubscriptions
{
    private readonly Dictionary<(string Connection, string Project), Watch> _entries = [];
    private readonly Dictionary<string, JwtSessionValidator.SessionIdentity> _connections = new(StringComparer.Ordinal);
    private readonly object _lock = new();

    public bool TryConnect(string connection, JwtSessionValidator.SessionIdentity identity)
    {
        lock (_lock)
        {
            if (_connections.Count >= 500 || _connections.Values.Count(x =>
                x.CompanyId == identity.CompanyId && x.EmployeeId == identity.EmployeeId) >= 5)
                return false;
            return _connections.TryAdd(connection, identity);
        }
    }

    public (string Connection, JwtSessionValidator.SessionIdentity Identity)[] Connections(string company, string employee)
    {
        lock (_lock) return _connections.Where(x => x.Value.CompanyId == company && x.Value.EmployeeId == employee)
            .Select(x => (x.Key, x.Value)).ToArray();
    }

    public (string Connection, JwtSessionValidator.SessionIdentity Identity)[] ConnectionSnapshot()
    {
        lock (_lock) return _connections.Select(x => (x.Key, x.Value)).ToArray();
    }

    public bool IsConnected(string connection, JwtSessionValidator.SessionIdentity identity)
    {
        lock (_lock) return _connections.TryGetValue(connection, out var current) && current == identity;
    }

    public bool TryWatch(string connection, JwtSessionValidator.SessionIdentity identity, string project)
    {
        lock (_lock)
        {
            if (!_connections.TryGetValue(connection, out var current) || current != identity)
                return false;
            var key = (connection, project);
            if (_entries.ContainsKey(key))
                return true;
            if (_entries.Count >= 500 || _entries.Keys.Count(x => x.Connection == connection) >= 5)
                return false;
            _entries[key] = new Watch(connection, identity, project);
            return true;
        }
    }

    public Watch[] Snapshot()
    {
        lock (_lock) return [.. _entries.Values];
    }

    public bool IsCurrent(Watch watch)
    {
        lock (_lock) return _entries.TryGetValue((watch.Connection, watch.Project), out var current)
            && ReferenceEquals(current, watch);
    }

    public void Remove(string connection, string project)
    {
        lock (_lock) _entries.Remove((connection, project));
    }

    public void RemoveIfCurrent(Watch watch)
    {
        lock (_lock)
        {
            var key = (watch.Connection, watch.Project);
            if (_entries.TryGetValue(key, out var current) && ReferenceEquals(current, watch))
                _entries.Remove(key);
        }
    }

    public void RemoveConnection(string connection)
    {
        lock (_lock)
        {
            _connections.Remove(connection);
            foreach (var key in _entries.Keys.Where(x => x.Connection == connection).ToArray())
                _entries.Remove(key);
        }
    }

    public sealed class Watch(string connection, JwtSessionValidator.SessionIdentity identity, string project)
    {
        public string Connection { get; } = connection;
        public JwtSessionValidator.SessionIdentity Identity { get; } = identity;
        public string Company => Identity.CompanyId;
        public string Employee => Identity.EmployeeId;
        public string Project { get; } = project;
        public ProjectStatusNotice? Last { get; set; }
    }
}

public sealed record ProjectStatusNotice(string ProjectId, string State, long? RequestedVersion,
    long? CompletedVersion, DateTime? LastSuccessAtUtc);

public sealed class ProjectStatusNotifier(ProjectStatusSubscriptions subscriptions,
    IServiceScopeFactory scopes, IHubContext<ProjectStatusHub> hub, ILogger<ProjectStatusNotifier> logger)
    : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(5));
        while (await timer.WaitForNextTickAsync(ct))
        {
            // Assistant-only connections may have no project watch. Prune
            // revoked sessions too, so they cannot consume the connection limit.
            try
            {
                await using var scope = scopes.CreateAsyncScope();
                var db = scope.ServiceProvider.GetRequiredService<SynTraceDbContext>();
                foreach (var connection in subscriptions.ConnectionSnapshot())
                    if (!await JwtSessionValidator.IsActiveAsync(db, connection.Identity, ct))
                        subscriptions.RemoveConnection(connection.Connection);
            }
            catch (Exception error) when (!ct.IsCancellationRequested)
            {
                logger.LogWarning("Realtime session cleanup failed ({ErrorType}).", error.GetType().Name);
            }

            foreach (var watch in subscriptions.Snapshot())
            {
                try
                {
                    await PublishAsync(watch, ct);
                }
                catch (Exception error) when (!ct.IsCancellationRequested)
                {
                    logger.LogWarning("Project status notification failed ({ErrorType}).", error.GetType().Name);
                }
            }
        }
    }

    private async Task PublishAsync(ProjectStatusSubscriptions.Watch watch, CancellationToken ct)
    {
        await using var scope = scopes.CreateAsyncScope();
        var access = scope.ServiceProvider.GetRequiredService<ProjectIntegrationAccess>();
        var permissions = scope.ServiceProvider.GetRequiredService<EmployeePermissionReader>();
        var db = scope.ServiceProvider.GetRequiredService<SynTraceDbContext>();
        if (!await JwtSessionValidator.IsActiveAsync(db, watch.Identity, ct))
        {
            subscriptions.RemoveConnection(watch.Connection);
            return;
        }
        if (!await permissions.CanReadProjectStatusAsync(watch.Company, watch.Employee, ct) ||
            await access.ReadProjectAsync(watch.Company, watch.Employee, watch.Project, ct) is null)
        {
            subscriptions.RemoveIfCurrent(watch);
            return;
        }

        var sync = await (from binding in db.Set<GitHubRepositoryBinding>().AsNoTracking()
            join connection in db.Set<GitHubConnection>() on binding.CompanyId equals connection.CompanyId
            join job in db.Set<GitHubRepositorySync>() on binding.Id equals job.BindingId
            where binding.CompanyId == watch.Company && binding.ProjectId == watch.Project && binding.IsActive
                && connection.InstallationId == binding.InstallationId && connection.IsActive && !connection.IsSuspended
                && !job.Revoked
            select new { job.LastFailure, job.RequestedVersion, job.CompletedVersion, job.LastSuccessAtUtc })
            .SingleOrDefaultAsync(ct);
        var state = sync is null ? "not-mapped"
            : sync.LastFailure is not null ? "retrying"
            : sync.RequestedVersion > sync.CompletedVersion ? "pending" : "synced";
        var notice = new ProjectStatusNotice(watch.Project, state, sync?.RequestedVersion,
            sync?.CompletedVersion, sync?.LastSuccessAtUtc);
        if (notice == watch.Last || !subscriptions.IsCurrent(watch))
            return;
        // Recheck authority and session after loading the notice.
        if (!await JwtSessionValidator.IsActiveAsync(db, watch.Identity, ct))
        {
            subscriptions.RemoveConnection(watch.Connection);
            return;
        }
        if (!await permissions.CanReadProjectStatusAsync(watch.Company, watch.Employee, ct) ||
            await access.ReadProjectAsync(watch.Company, watch.Employee, watch.Project, ct) is null)
        {
            subscriptions.RemoveIfCurrent(watch);
            return;
        }
        if (!subscriptions.IsCurrent(watch))
            return;
        await hub.Clients.Client(watch.Connection).SendAsync("ProjectStatusChanged", notice, ct);
        watch.Last = notice;
    }
}
