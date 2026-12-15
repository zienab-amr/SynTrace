using Microsoft.Extensions.Hosting;

namespace SynTrace.Infrastructure.Options;

public sealed class JiraWriteDispatchOptions
{
    public const string SectionName = "JiraWriteDispatch";

    public bool EnableDispatch { get; set; }
    public string AllowedJiraProjects { get; set; } = string.Empty;

    public bool AllowsProject(string? cloudId, string? projectKey)
    {
        if (string.IsNullOrWhiteSpace(cloudId) ||
            string.IsNullOrWhiteSpace(projectKey) ||
            cloudId.Contains(':'))
            return false;

        var requestedCloudId = cloudId.Trim();
        if (requestedCloudId.Length == 0 ||
            requestedCloudId.Any(char.IsWhiteSpace) ||
            requestedCloudId.Contains('*'))
            return false;

        var key = projectKey.Trim();
        if (key.Length is < 2 or > 64 ||
            !char.IsAsciiLetter(key[0]) ||
            key.Any(c => !(char.IsAsciiLetterOrDigit(c) || c == '_')))
            return false;

        var configured = AllowedJiraProjects.Split(
            ',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

        // A lone "*" is the explicit Staging-only opt-in for every Jira Cloud
        // site and every project. It must not be combined with narrower entries.
        if (configured.Length == 1 && configured[0] == "*")
            return true;
        if (configured.Contains("*", StringComparer.Ordinal))
            return false;

        // Entries must be scoped to one exact Jira Cloud ID. A project key
        // selects one project; "<Cloud ID>:*" selects all projects on that
        // site only. Bare wildcards and tenant-wide entries are rejected.
        if (configured.Length == 0 || configured.Any(entry =>
        {
            var separator = entry.IndexOf(':');
            if (separator <= 0 || separator != entry.LastIndexOf(':') ||
                separator == entry.Length - 1)
                return true;

            var allowedCloudId = entry[..separator].Trim();
            var allowedKey = entry[(separator + 1)..].Trim();
            if (allowedCloudId.Length == 0 ||
                allowedCloudId.Any(char.IsWhiteSpace) ||
                allowedCloudId.Contains('*'))
                return true;

            if (allowedKey == "*")
                return false;

            return allowedKey.Length is < 2 or > 64 ||
                !char.IsAsciiLetter(allowedKey[0]) ||
                allowedKey.Any(c => !(char.IsAsciiLetterOrDigit(c) || c == '_'));
        }))
            return false;

        return configured.Any(entry =>
        {
            var separator = entry.IndexOf(':');
            var allowedCloudId = entry[..separator].Trim();
            var allowedKey = entry[(separator + 1)..].Trim();

            return string.Equals(allowedCloudId, requestedCloudId, StringComparison.OrdinalIgnoreCase) &&
                (allowedKey == "*" || string.Equals(allowedKey, key, StringComparison.OrdinalIgnoreCase));
        });
    }
}

public static class JiraWriteDispatchGate
{
    public static bool IsEnabled(
        JiraWriteDispatchOptions options,
        IHostEnvironment environment,
        string? cloudId,
        string? projectKey)
    {
        if (!string.Equals(environment.EnvironmentName, Environments.Staging,
            StringComparison.OrdinalIgnoreCase))
            return false;

        return options.EnableDispatch && options.AllowsProject(cloudId, projectKey);
    }
}
