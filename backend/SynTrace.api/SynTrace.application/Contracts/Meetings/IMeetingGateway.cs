using System.Text.Json;
using System.Text.Json.Serialization;

namespace SynTrace.Application.Contracts.Meetings;

// LinkedSourceId: a correction of an approved meeting (the AI links the new note to the original).
public sealed record CreateMeetingRequest(string ProjectKey, string SourceType, string? Title,
    string? MeetingDate, string? Text, string? PdfBase64, JsonElement? Glossary, string? LinkedSourceId = null,
    string? PdfKind = null);
public sealed record ReviewMeetingRequest(IReadOnlyList<string>? Approve, IReadOnlyList<string>? Delete,
    IReadOnlyDictionary<string, string[]>? Links);
[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record MeetingDraftSubtaskRequest(string Title, string? Tag = null, string? Assignee = null);
[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public sealed record ReviewMeetingDraftRequest(int? ExpectedRevision, string Action,
    string? Title = null, string? Description = null,
    IReadOnlyList<string>? Acceptance = null, IReadOnlyList<MeetingDraftSubtaskRequest>? Subtasks = null);
public sealed record EditMeetingDocumentRequest(string Text);
public sealed record RewriteMeetingDocumentRequest(string Instruction, JsonElement? Part);
public sealed record EditRequirementRequest(string Text);
public sealed record StartLiveSessionRequest(string ProjectKey, string? Title);
public sealed record LiveAssistRequest(string? Transcript, string? Question, IReadOnlyList<string>? Dismiss);
public sealed record LiveWrapUpRequest(string Transcript);
public sealed record LiveEndRequest(string? Transcript, string? MeetingDate);
public sealed record MeetingGatewayResult(int StatusCode, byte[] Body, string ContentType, string? FileName = null);

// Backend-to-AI contract only; never bind this model from a public controller.
// AI must atomically compare the reviewed content and acquire or verify the
// same durable reservation. Neither a timeout nor a webhook releases it.
public sealed record MeetingPublicationReservationRequest(
    string ProjectKey, string ItemId, Guid PublicationId, int ApprovedRevision, string PayloadFingerprint,
    string JiraProjectId, string JiraProjectKey, string CloudId,
    string Title, string? Description, IReadOnlyList<string> Acceptance,
    IReadOnlyList<MeetingPublicationSubtask> Subtasks, string JiraLabel,
    string? ParentIssueId, string? ParentIssueKey);

// Completion is a distinct idempotent acknowledgement of recorded Jira
// results, not a request to create Jira issues or release uncertain attempts.
public sealed record MeetingPublicationIssueResult(int StepIndex, string IssueId, string IssueKey);
public sealed record MeetingPublicationCompletionRequest(
    string ProjectKey, string ItemId, Guid PublicationId, int ApprovedRevision, string PayloadFingerprint,
    string JiraProjectId, string JiraProjectKey, string CloudId,
    IReadOnlyList<MeetingPublicationIssueResult> Issues);

public interface IMeetingGateway
{
    Task CompletePublicationAsync(string id, string draftId,
        MeetingPublicationCompletionRequest input, CancellationToken ct);
    Task EnsurePublicationReservationAsync(string id, string draftId,
        MeetingPublicationReservationRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> CreateAsync(CreateMeetingRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> GetAsync(string id, CancellationToken ct);
    Task<MeetingGatewayResult> GetDocumentAsync(string id, CancellationToken ct);
    Task<MeetingGatewayResult> EditDocumentAsync(string id, EditMeetingDocumentRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> RewriteDocumentAsync(string id, RewriteMeetingDocumentRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> ReviewAsync(string id, ReviewMeetingRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> ReviewDraftAsync(string id, string draftId, ReviewMeetingDraftRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> OriginalAsync(string id, int? page, CancellationToken ct);
    Task<MeetingGatewayResult> GetPdfAsync(string id, CancellationToken ct);
    Task<MeetingGatewayResult> RetryAsync(string id, CancellationToken ct);
    Task<MeetingGatewayResult> DeleteAsync(string id, CancellationToken ct);
    Task<MeetingGatewayResult> ListAsync(string projectKey, string? status, CancellationToken ct);
    Task<MeetingGatewayResult> GetRequirementsAsync(string projectKey, string? query, CancellationToken ct);
    Task<MeetingGatewayResult> EditRequirementAsync(string requirementId, EditRequirementRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> GetOpenQuestionsAsync(string projectKey, CancellationToken ct);
    Task<MeetingGatewayResult> StartLiveSessionAsync(StartLiveSessionRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> GetLiveSessionAsync(string sessionId, CancellationToken ct);
    Task<MeetingGatewayResult> AssistLiveSessionAsync(string sessionId, LiveAssistRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> WrapUpLiveSessionAsync(string sessionId, LiveWrapUpRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> EndLiveSessionAsync(string sessionId, LiveEndRequest input, CancellationToken ct);
    Task<MeetingGatewayResult> DeleteLiveSessionAsync(string sessionId, CancellationToken ct);
}
