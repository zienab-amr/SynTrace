namespace SynTrace.Application.DTOs.Responses;

public sealed record OrganizationSetupReadinessDTO(
    bool OrganizationRegistered, bool TeamCreated, bool ProjectCreated,
    bool JiraConnected, bool GitHubConnected);

public sealed record OrganizationOnboardingDTO(
    string CompanyId, string OrganizationName, string Status, bool IsFinished,
    int CurrentStep, int TotalSteps, string? Industry, string? TeamSize,
    DateTimeOffset? UpdatedAt, DateTimeOffset? FinishedAt, string Revision,
    OrganizationSetupReadinessDTO Steps);
