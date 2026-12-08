using System.ComponentModel.DataAnnotations;
using System.Text.Json.Serialization;

namespace SynTrace.Application.Contracts.Meetings;

public sealed record PublishedDraft(string JiraKey, string? Url, IReadOnlyList<string> SubtaskKeys,
    IReadOnlyList<string> FailedSubtasks);

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record MeetingPublicationRequest(
    [property: Required, Range(0, int.MaxValue)] int? ExpectedRevision,
    [property: Required] Guid? RequestId,
    [property: StringLength(64)] string? ParentIssueTypeId = null,
    [property: StringLength(64)] string? SubtaskIssueTypeId = null,
    [property: StringLength(64, MinimumLength = 64)] string? PayloadFingerprint = null);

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
    bool ReadyForStaging, bool PublicationEnabled, bool Published);

/// <summary>Prepares an approved draft; publication remains gated until the durable ledger is ready.</summary>
public interface IMeetingDraftPublisher
{
    Task<MeetingPublicationPreparation> PrepareAsync(string meetingId, string draftId,
        MeetingPublicationRequest input, CancellationToken ct);
    Task<PublishedDraft> PublishAsync(string meetingId, string draftId, MeetingPublicationRequest input,
        CancellationToken ct);
}
