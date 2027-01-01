namespace SynTrace.Application.Contracts.Meetings;

public static class MeetingPermission
{
    public const string ClaimType = "syntrace:meeting-permission";
    public const string ReadApproved = "Meetings.ReadApproved";
    public const string UseAgent = "Meetings.UseAgent";
    public const string Approve = "Meetings.Approve";
    public const string PublishJiraTasks = "Meetings.PublishJiraTasks";
    public const string Create = "Meetings.Create";
    public const string ReadPending = "Meetings.ReadPending";
    public const string Edit = "Meetings.Edit";
    public const string Delete = "Meetings.Delete";
    public const string ExportPdf = "Meetings.ExportPdf";
    public const string ManageLiveSessions = "Meetings.ManageLiveSessions";

    public static IReadOnlyList<string> All { get; } = Array.AsReadOnly(new[]
    {
        ReadApproved, UseAgent, Approve, PublishJiraTasks, Create, ReadPending,
        Edit, Delete, ExportPdf, ManageLiveSessions
    });
}

// Shared operation requirements. Meeting feature grants never replace project scope.
public static class MeetingOperationPolicy
{
    // AI uppercases meeting project IDs. SQL can return the same local GUID in
    // lowercase. Preserve the original wire identity and require exact Jira keys.
    public static bool IsPublicationProjectInScope(
        IReadOnlyCollection<string> meetingProjects, IReadOnlyCollection<string> jiraKeys,
        string project, string jiraKey)
    {
        if (string.IsNullOrWhiteSpace(project) || string.IsNullOrWhiteSpace(jiraKey) ||
            !jiraKeys.Contains(jiraKey, StringComparer.Ordinal))
            return false;
        if (meetingProjects.Contains(project, StringComparer.Ordinal))
            return true;
        return project.Length == 36 && Guid.TryParseExact(project, "D", out var id) &&
            id != Guid.Empty && string.Equals(project, id.ToString("D"), StringComparison.OrdinalIgnoreCase) &&
            meetingProjects.Contains(project, StringComparer.OrdinalIgnoreCase);
    }

    public static bool CanCreate(IReadOnlySet<string> grants) =>
        grants.Contains(MeetingPermission.Create) && grants.Contains(MeetingPermission.ReadPending);

    public static bool CanReview(IReadOnlySet<string> grants) =>
        grants.Contains(MeetingPermission.Approve) && grants.Contains(MeetingPermission.ReadPending);

    // Draft review concerns an approved meeting, not a pending meeting review.
    // Approval without edits needs Approve; changing draft content needs Edit.
    public static bool CanReviewDraft(IReadOnlySet<string> grants, bool approve, bool hasEdits) =>
        grants.Contains(MeetingPermission.ReadApproved) &&
        (!approve || grants.Contains(MeetingPermission.Approve)) &&
        (!(hasEdits || !approve) || grants.Contains(MeetingPermission.Edit));

    public static bool CanPublishJiraTasks(IReadOnlySet<string> grants) =>
        grants.Contains(MeetingPermission.PublishJiraTasks) && grants.Contains(MeetingPermission.ReadApproved);

    // The current AI live-session implementation reads approved meeting history and open questions.
    public static bool CanUseLiveAgent(IReadOnlySet<string> grants) =>
        grants.Contains(MeetingPermission.ManageLiveSessions) &&
        grants.Contains(MeetingPermission.UseAgent) && grants.Contains(MeetingPermission.ReadApproved);

    // The existing chat agent can also save a transcript for review when the meeting ends.
    // Its boolean contract cannot authorize those operations independently yet.
    public static bool CanUseChatAgent(IReadOnlySet<string> grants) =>
        CanUseLiveAgent(grants) && CanCreate(grants);
}

public sealed record MeetingAssistantPermissions(
    bool CanReadApprovedMeetings,
    bool CanUseMeetingAgent,
    bool CanApproveMeeting,
    bool CanPublishJiraTasks)
{
    public static MeetingAssistantPermissions From(IReadOnlySet<string> grants) => new(
        grants.Contains(MeetingPermission.ReadApproved),
        MeetingOperationPolicy.CanUseChatAgent(grants),
        MeetingOperationPolicy.CanReview(grants),
        MeetingOperationPolicy.CanPublishJiraTasks(grants));
}

public interface IMeetingPermissionService
{
    Task<IReadOnlySet<string>> GetForEmployeeAsync(string companyId, string employeeId, CancellationToken ct);
    Task<IReadOnlyList<string>> GetForRoleAsync(string roleId, CancellationToken ct);
    Task<IReadOnlyList<string>> ReplaceForRoleAsync(string roleId, IReadOnlyList<string> permissions, CancellationToken ct);
}
