using System.Text.Json;
using SynTrace.Domain.Entities;

namespace SynTrace.Infrastructure.Services.Meetings;

internal static class MeetingTranscriptProtocol
{
    internal const string Mode = "paged-v1";

    internal static object StartPayload(MeetingRoom room) => room.UseIncrementalAiTranscript
        ? (object)new { companyId = room.CompanyId, allowedProjects = new[] { room.ProjectId },
            projectKey = room.ProjectId, title = room.Title, startedBy = room.HostEmployeeId, transcriptMode = Mode }
        : new { companyId = room.CompanyId, allowedProjects = new[] { room.ProjectId },
            projectKey = room.ProjectId, title = room.Title, startedBy = room.HostEmployeeId };

    internal static object Reference(MeetingRoom room, long after, long through) =>
        new { mode = Mode, meetingId = room.Id, afterSequence = after, throughSequence = through };

    internal static bool MatchesMode(MeetingRoom room, JsonElement root) =>
        !room.UseIncrementalAiTranscript || root.ValueKind == JsonValueKind.Object &&
        root.TryGetProperty("transcriptMode", out var mode) && mode.ValueKind == JsonValueKind.String && mode.GetString() == Mode;

    internal static bool ExactSequence(JsonElement root, string name, long expected) =>
        root.ValueKind == JsonValueKind.Object && root.TryGetProperty(name, out var value) &&
        value.ValueKind == JsonValueKind.Number && value.TryGetInt64(out var actual) && actual == expected;

    internal static bool AcknowledgesAnalysis(MeetingRoom room, JsonElement root, long through) =>
        room.UseIncrementalAiTranscript ? ExactSequence(root, "processedThroughSequence", through)
        : root.ValueKind == JsonValueKind.Object && root.TryGetProperty("linesSeen", out var seen) &&
          seen.ValueKind == JsonValueKind.Number && seen.TryGetInt64(out var lines) &&
          lines >= Math.Max(0, through - 1) && lines <= through;
}
