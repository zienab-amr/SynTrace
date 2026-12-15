using System.ComponentModel.DataAnnotations;
using System.Text.Json.Serialization;

namespace SynTrace.Application.Contracts.Meetings;

public sealed record PublishedDraft(string JiraKey, string? Url, IReadOnlyList<string> SubtaskKeys,
    IReadOnlyList<string> FailedSubtasks);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record MeetingSubtaskAssigneeChoice(int Ordinal, string? AccountId = null,
    string? Search = null, int StartAt = 0);
public sealed record MeetingSubtaskAssigneeSelection(int Ordinal, string AccountId);
public sealed record MeetingAssigneeOption(string AccountId, string DisplayName);
public sealed record MeetingSubtaskAssigneeOptions(int Ordinal, string? SuggestedName, string? SelectedAccountId,
    IReadOnlyList<MeetingAssigneeOption> Options, int? NextStartAt, bool SearchLimited);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record MeetingPublicationRequest(
    [property: Required, Range(0, int.MaxValue)] int? ExpectedRevision,
    [property: Required] Guid? RequestId,
    [property: StringLength(64)] string? ParentIssueTypeId = null,
    [property: StringLength(64)] string? SubtaskIssueTypeId = null,
    [property: StringLength(64, MinimumLength = 64)] string? PayloadFingerprint = null,
    IReadOnlyList<MeetingSubtaskAssigneeChoice>? AssigneeChoices = null);

public sealed record MeetingPublicationIssueType(string Id, string Name);
public sealed record MeetingPublicationBlocker(string Code, string? Field = null, string? Detail = null);
public sealed record MeetingPublicationSubtask(int Ordinal, string Title, string? Tag, string? Assignee);
public sealed record MeetingPublicationPreparation(
    int ContractVersion, string MeetingId, string DraftId, int ExpectedRevision, Guid RequestId,
    string ProjectKey, string Title, string? Description, IReadOnlyList<string> Acceptance,
    IReadOnlyList<MeetingPublicationSubtask> Subtasks,
    string? ParentIssueTypeId, string? SubtaskIssueTypeId,
    IReadOnlyList<MeetingPublicationIssueType> ParentIssueTypes,
    IReadOnlyList<MeetingPublicationIssueType> SubtaskIssueTypes,
    IReadOnlyList<MeetingPublicationBlocker> Blockers, string? PayloadFingerprint,
    bool ReadyForStaging, bool PublicationEnabled, bool Published,
    IReadOnlyList<MeetingSubtaskAssigneeOptions> SubtaskAssignees);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record MeetingPublicationRecoveryRequest(
    [property: Required, Range(0, int.MaxValue)] int? ExpectedRevision,
    [property: Required] Guid? RequestId,
    [property: Required, StringLength(64, MinimumLength = 64)] string PayloadFingerprint,
    bool RearmNotSent = false);
public sealed record MeetingPublicationRecoveryResult(string Observation, MeetingPublicationStatus Publication);

public sealed record MeetingPublicationStepStatus(int StepIndex, int? ParentStepIndex, string Operation,
    string State, string? ResultIssueKey, int? HttpStatus, DateTime? AttemptStartedAtUtc, DateTime? CompletedAtUtc,
    bool RecoveryEligible);
public sealed record MeetingPublicationStatus(int ContractVersion, Guid PublicationId, string MeetingId,
    string DraftId, int ApprovedRevision, Guid RequestId, string PayloadFingerprint, string State,
    bool PublicationEnabled, bool Published, string? JiraKey, IReadOnlyList<string> SubtaskKeys,
    IReadOnlyList<MeetingPublicationStepStatus> Steps, bool AiCompletionSynced);

/// <summary>Prepares an approved draft; publication remains gated until the durable ledger is ready.</summary>
public interface IMeetingDraftPublisher
{
    Task<MeetingPublicationPreparation> PrepareAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct);
    Task<MeetingPublicationStatus> StageAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct);
    Task<MeetingPublicationStatus> ReadStatusAsync(string meetingId, string draftId, CancellationToken ct);
    Task<MeetingPublicationRecoveryResult> RecoverAsync(string meetingId, string draftId, int stepIndex,
        MeetingPublicationRecoveryRequest input, CancellationToken ct);
    Task<MeetingPublicationStatus> PublishAsync(string meetingId, string draftId, MeetingPublicationRequest input,
        CancellationToken ct);
    Task<MeetingPublicationStatus> ExecuteStepAsync(string meetingId, string draftId, int stepIndex,
        MeetingPublicationRequest input, CancellationToken ct);
    Task<MeetingPublicationStatus> CompleteAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct);
}
