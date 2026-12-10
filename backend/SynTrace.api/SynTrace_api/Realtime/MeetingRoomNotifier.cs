using System.Collections.Concurrent;
using Microsoft.AspNetCore.SignalR;
using SynTrace.Infrastructure.Identity;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Meetings;

namespace SynTrace.Api.Realtime;

// One private meeting watch per existing authenticated hub connection.
public sealed class MeetingRoomSubscriptions
{
    public sealed class Watch(string connection, JwtSessionValidator.SessionIdentity identity, Guid meetingId)
    {
        public string Connection { get; } = connection;
        public JwtSessionValidator.SessionIdentity Identity { get; } = identity;
        public Guid MeetingId { get; } = meetingId;
        public string? LastVersion { get; set; }
    }

    private readonly ConcurrentDictionary<string, Watch> _entries = new(StringComparer.Ordinal);
    public void WatchMeeting(string connection, JwtSessionValidator.SessionIdentity identity, Guid meetingId) =>
        _entries[connection] = new(connection, identity, meetingId);
    public Watch[] Snapshot() => _entries.Values.ToArray();
    public bool IsCurrent(Watch watch) => _entries.TryGetValue(watch.Connection, out var current) &&
        ReferenceEquals(watch, current);
    public void RemoveIfCurrent(Watch watch) =>
        ((ICollection<KeyValuePair<string, Watch>>)_entries).Remove(new(watch.Connection, watch));
    public void Remove(string connection, Guid meetingId)
    {
        if (_entries.TryGetValue(connection, out var watch) && watch.MeetingId == meetingId)
            RemoveIfCurrent(watch);
    }
    public void RemoveConnection(string connection) => _entries.TryRemove(connection, out _);
}

public sealed class MeetingRoomNotifier(MeetingRoomSubscriptions subscriptions, ProjectStatusSubscriptions connections,
    IServiceScopeFactory scopes, IHubContext<ProjectStatusHub> hub, ILogger<MeetingRoomNotifier> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken ct)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(2));
        while (await timer.WaitForNextTickAsync(ct))
        {
            foreach (var watch in subscriptions.Snapshot())
            {
                try
                {
                    await using var scope = scopes.CreateAsyncScope();
                    var db = scope.ServiceProvider.GetRequiredService<SynTraceDbContext>();
                    var access = scope.ServiceProvider.GetRequiredService<LiveRoomCopilotAccess>();
                    if (!connections.IsConnected(watch.Connection, watch.Identity) ||
                        !await JwtSessionValidator.IsActiveAsync(db, watch.Identity, ct))
                    {
                        subscriptions.RemoveIfCurrent(watch);
                        continue;
                    }
                    var room = await access.ResolveAsync(watch.Identity.CompanyId, watch.Identity.EmployeeId, watch.MeetingId, ct);
                    if (room is null)
                    {
                        subscriptions.RemoveIfCurrent(watch);
                        continue;
                    }
                    var version = string.Join("|", room.Status, room.ProcessingStatus, room.NextTranscriptSequence,
                        room.AiAnalyzedSequence, room.AiAnalysisInFlight, room.AiLastAttemptAtUtc?.Ticks,
                        room.AiAnalysisError, room.CaptureSealedAtUtc?.Ticks, room.CaptureIncomplete, room.AnalysisSourceId, room.AiRecoveredOperationId);
                    if (version == watch.LastVersion || !subscriptions.IsCurrent(watch)) continue;
                    // Invalidation only: do not place transcript or suggestions
                    // in SignalR messages, room groups, or provider data channels.
                    if (!await JwtSessionValidator.IsActiveAsync(db, watch.Identity, ct) ||
                        await access.ResolveAsync(watch.Identity.CompanyId, watch.Identity.EmployeeId, watch.MeetingId, ct) is null)
                    {
                        subscriptions.RemoveIfCurrent(watch);
                        continue;
                    }
                    if (!subscriptions.IsCurrent(watch) || !connections.IsConnected(watch.Connection, watch.Identity)) continue;
                    await hub.Clients.Client(watch.Connection).SendAsync("meetingRoomChanged", new
                    {
                        meetingId = room.Id, transcriptSequence = room.NextTranscriptSequence - 1,
                        analyzedSequence = room.AiAnalyzedSequence, isBusy = room.AiAnalysisInFlight,
                        meetingStatus = room.Status.ToString(), processingStatus = room.ProcessingStatus.ToString()
                    }, ct);
                    watch.LastVersion = version;
                }
                catch (Exception ex) when (!ct.IsCancellationRequested)
                {
                    logger.LogWarning("Private meeting notification failed ({ErrorType}).", ex.GetType().Name);
                }
            }
        }
    }
}
