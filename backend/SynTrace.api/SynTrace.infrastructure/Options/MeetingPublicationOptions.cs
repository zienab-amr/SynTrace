using Microsoft.Extensions.Hosting;

namespace SynTrace.Infrastructure.Options;

public sealed class MeetingPublicationOptions
{
    public const string SectionName = "MeetingPublication";

    // External Jira writes must be explicitly enabled for a Staging deployment.
    public bool EnableJiraDispatch { get; set; }

    // Comma-separated Jira project keys permitted for controlled publication tests.
    // A standalone "*" allows every project mapped to the current tenant.
    public string AllowedJiraProjectKeys { get; set; } = string.Empty;

    public bool AllowsProject(string? projectKey)
    {
        if (string.IsNullOrWhiteSpace(projectKey)) return false;

        var allowedKeys = AllowedJiraProjectKeys.Split(
            ',',
            StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

        // This is only the publication allowlist. Tenant mapping, employee project
        // access, and Jira CREATE_ISSUES/BROWSE_PROJECTS permissions are validated
        // independently by MeetingDraftPublisher before any external write.
        return allowedKeys.Contains("*", StringComparer.Ordinal) ||
            allowedKeys.Contains(projectKey.Trim(), StringComparer.OrdinalIgnoreCase);
    }
}

public static class MeetingPublicationDispatchGate
{
    public static bool IsConfigured(
        AiServiceOptions ai,
        MeetingPublicationOptions publication,
        IHostEnvironment environment)
    {
        if (!string.Equals(environment.EnvironmentName, Environments.Staging, StringComparison.OrdinalIgnoreCase))
            return false;

        if (!publication.EnableJiraDispatch ||
            string.IsNullOrWhiteSpace(publication.AllowedJiraProjectKeys) ||
            !ai.EnableMeetingContract ||
            string.IsNullOrWhiteSpace(ai.ApiKey) ||
            !Uri.TryCreate(ai.BaseUrl, UriKind.Absolute, out var aiEndpoint) ||
            aiEndpoint.Scheme is not ("http" or "https"))
            return false;

        return true;
    }

    public static bool IsEnabled(
        AiServiceOptions ai,
        MeetingPublicationOptions publication,
        IHostEnvironment environment,
        string? jiraProjectKey) =>
        IsConfigured(ai, publication, environment) && publication.AllowsProject(jiraProjectKey);
}
