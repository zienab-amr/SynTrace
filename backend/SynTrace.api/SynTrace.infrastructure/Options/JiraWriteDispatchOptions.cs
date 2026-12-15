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
            cloudId.Contains(':', StringComparison.Ordinal))
            return false;

        var key = projectKey.Trim();
        if (key.Length is < 2 or > 64 ||
            !char.IsAsciiLetter(key[0]) ||
            key.Any(c => !(char.IsAsciiLetterOrDigit(c) || c == '_')))
            return false;

        var configured = AllowedJiraProjects.Split(
            ',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

        // This is deliberately a Cloud ID + project-key allowlist. No wildcard,
        // project-key-only, tenant-wide, or prefix entries are accepted.
        if (configured.Length == 0 || configured.Any(entry =>
        {
            var separator = entry.IndexOf(':');
            if (separator <= 0 || separator != entry.LastIndexOf(':') ||
                separator == entry.Length - 1)
                return true;

            var allowedCloudId = entry[..separator].Trim();
            var allowedKey = entry[(separator + 1)..].Trim();
            return allowedCloudId.Length == 0 ||
                allowedCloudId.Any(char.IsWhiteSpace) ||
                allowedKey.Length is < 2 or > 64 ||
                !char.IsAsciiLetter(allowedKey[0]) ||
                allowedKey.Any(c => !(char.IsAsciiLetterOrDigit(c) || c == '_'));
        }))
            return false;

        var requested = cloudId.Trim() + ":" + key;
        return configured.Contains(requested, StringComparer.OrdinalIgnoreCase);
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
