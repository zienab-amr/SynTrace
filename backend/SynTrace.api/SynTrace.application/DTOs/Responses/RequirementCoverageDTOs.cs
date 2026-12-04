namespace SynTrace.Application.DTOs.Responses;

// All counts concern only visible, synchronized evidence. Null source counts
// mean the source cannot be evaluated, not zero coverage.
public sealed record RequirementJiraCoverageDTO(string State, int? LinkedWorkItems = null,
    int? DoneWorkItems = null, int? OpenWorkItems = null, int? UnknownWorkItemStatus = null,
    int? UnclassifiedIssues = null, int? LinkedDefects = null, int? OpenDefects = null,
    int? ClosedInJiraDefects = null, int? UnknownDefectStatus = null, int? NeedsReviewLinks = null);

public sealed record RequirementGitHubCoverageDTO(string State, bool CanReadActivity, bool CanReadCode,
    int? ConfirmedCommits = null, int? ConfirmedPullRequests = null, int? ConfirmedFiles = null,
    int? NeedsReviewLinks = null);

public sealed record RequirementTestingCoverageDTO(int CurrentCases, int PriorRevisionCases,
    int ExecutedCases, int ReportedPassed, int ReportedFailed, int Blocked, int NotExecuted,
    int UnknownOutcome, decimal? ExecutionCoveragePercent, decimal? ReportedPassCoveragePercent,
    string State, string EvidenceType = "manualReported");

public sealed record RequirementCoverageDTO(Guid RequirementId, Guid EvidenceId, int SourceVersion,
    DateTime CalculatedAtUtc, RequirementJiraCoverageDTO Jira, RequirementGitHubCoverageDTO GitHub,
    RequirementTestingCoverageDTO Testing);
