using System.Text.Json;

namespace SynTrace.Application.Contracts.Meetings;

public sealed record MeetingCopilotQuestion(string Question);
public sealed record MeetingCopilotDismiss(string SuggestionId);
public sealed record MeetingCopilotState(Guid MeetingId, string MeetingStatus, string ProcessingStatus,
    bool IsBusy, long TranscriptSequence, long AnalyzedSequence, string? Error, JsonElement Suggestions, Guid? RecoveredAnswerOperationId = null,
    string? EvidenceScopeId = null);
public sealed record MeetingCopilotActionResponse(JsonElement Suggestions, JsonElement? Answer,
    string? EvidenceScopeId = null);

public sealed record MeetingRecoveredAnswer(Guid OperationId, JsonElement? Answer);

public interface IMeetingCopilotService
{
    Task<MeetingCopilotState> GetAsync(Guid id, CancellationToken ct);
    Task<MeetingRecoveredAnswer> ReadRecoveredAnswerAsync(Guid id, Guid operationId, CancellationToken ct);
    Task<MeetingCopilotActionResponse> AskAsync(Guid id, MeetingCopilotQuestion request, CancellationToken ct);
    Task<MeetingCopilotActionResponse> DismissAsync(Guid id, MeetingCopilotDismiss request, CancellationToken ct);
    Task<MeetingCopilotActionResponse> WrapUpAsync(Guid id, CancellationToken ct);
}
