using System.Text.Json.Serialization;
using SynTrace.Application.Contracts.Meetings;

namespace SynTrace.Application.Contracts.Assistant;

public sealed record AssistantLink(string Key, string Url)
{
    public string? SourceType { get; init; }
    public string? Title { get; init; }
    public string? Repository { get; init; }
    public string? CommitSha { get; init; }
    public string? FilePath { get; init; }
    public int? StartLine { get; init; }
    public int? EndLine { get; init; }
    public DateTimeOffset? SourceUpdatedAt { get; init; }
}
public sealed record AssistantHistoryTurn(string Question, string Answer);
public sealed record AssistantAnswer(string Status, string Answer, IReadOnlyList<AssistantLink> Links, string CorrelationId)
{
    // Up to four short answers when the assistant asked one question back (shown as buttons).
    public IReadOnlyList<string>? Choices { get; init; }
    // Only when the message was about a meeting in this chat (live help, or which project).
    public System.Text.Json.JsonElement? Meeting { get; init; }
}
public enum AssistantFailure { None, BadRequest, Misconfigured, Unavailable, Cancelled, RateLimited, NotFound, Forbidden, Retryable }
public sealed record AssistantResult(AssistantAnswer? Answer, AssistantFailure Failure)
{
    public bool IsWorking { get; init; }
}
// Versioned internal authorization contract. Every source scope is deny-by-default;
// the receiving service must enforce both the matching grant and the resource scope.
public sealed record AssistantSourceScopes(
    IReadOnlyList<string> JiraProjectKeys,
    IReadOnlyList<string> DocumentationProjectIds,
    IReadOnlyList<string> RequirementsProjectIds,
    IReadOnlyList<string> MeetingKnowledgeProjectIds,
    IReadOnlyList<string> MeetingProjectIds,
    IReadOnlyList<string> GitHubProjectIds,
    IReadOnlyList<string> GitHubBindingIds,
    long? GitHubUserId,
    string? GitHubLogin)
{
    // Additive v1 field. Older producers may omit it; new requests always send an array.
    [JsonPropertyName("gitHubJiraProjectBindings")]
    public IReadOnlyList<AssistantGitHubJiraProjectBinding> GitHubJiraProjectBindings { get; init; } = [];
}

public sealed record AssistantGitHubJiraProjectBinding(
    [property: JsonPropertyName("bindingId")] string BindingId,
    [property: JsonPropertyName("synTraceProjectId")] string SynTraceProjectId,
    [property: JsonPropertyName("jiraProjectKey")] string JiraProjectKey);

public sealed record AssistantFeatureAuthorization(
    int ContractVersion,
    string AuthorizationRevision,
    IReadOnlyList<string> EffectivePermissions,
    AssistantSourceScopes SourceScopes);

public sealed record AssistantProjectScope(IReadOnlyList<string> JiraKeys, IReadOnlyList<string> SynTraceProjectIds)
{
    public AssistantFeatureAuthorization? FeatureAuthorization { get; init; }
    public string? EmployeeDisplayName { get; init; }
    public long? GitHubUserId { get; init; }
    public string? GitHubLogin { get; init; }
    public IReadOnlyList<string> AllowedGitHubBindingIds { get; init; } = [];
    public MeetingAssistantPermissions? MeetingPermissions { get; init; }
    // The legacy AI contract shares SynTrace project IDs between GitHub and all approved
    // knowledge kinds. Keep the independently authorized meeting scope separate from it.
    public IReadOnlyList<string>? AuthorizedMeetingProjectIds { get; init; }
    public IReadOnlyList<string> MeetingProjectIds => AuthorizedMeetingProjectIds ??
        JiraKeys.Concat(SynTraceProjectIds).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
}

public interface IAssistantClient
{
    Task<AssistantResult> AskAsync(
        string question,
        string companyId,
        string employeeId,
        AssistantProjectScope scope,
        string correlationId,
        string? jiraAccountId,
        string conversationId,
        IReadOnlyList<AssistantHistoryTurn> history,
        IReadOnlyList<string> addedTo,
        IReadOnlyList<string> quotedExcerpts,
        bool clearAiMemory,
        CancellationToken cancellationToken,
        string? transcript = null,
        string? meetingDate = null,
        Func<string, CancellationToken, Task>? onDelta = null);

    Task<AssistantResult> PollAsync(string correlationId, string companyId, string employeeId,
        CancellationToken cancellationToken);

    // True means the AI service acknowledged cancellation, not that a provider's
    // already executing model call was synchronously interrupted.
    Task<bool> CancelAsync(string correlationId, CancellationToken cancellationToken);
}
