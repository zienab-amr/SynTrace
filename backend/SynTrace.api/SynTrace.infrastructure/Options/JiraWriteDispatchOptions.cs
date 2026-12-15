using Microsoft.Extensions.Hosting;

namespace SynTrace.Infrastructure.Options;

public sealed class JiraWriteDispatchOptions
{
    public const string SectionName = "JiraWriteDispatch";

    public bool EnableDispatch { get; set; }
    public string AllowedJiraProjectKeys { get; set; } = string.Empty;

    public bool AllowsProject(string? projectKey)
    {
        if (string.IsNullOrWhiteSpace(projectKey))
            return false;

        var configured = AllowedJiraProjectKeys.Split(
            ',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

        // General Jarvis Write intentionally does not support a wildcard.
        // Require every configured entry to be an explicit Jira project key.
        if (configured.Length == 0 || configured.Any(key =>
            key.Length is < 2 or > 64 ||
            !char.IsAsciiLetter(key[0]) ||
            key.Any(c => !(char.IsAsciiLetterOrDigit(c) || c == '_'))))
            return false;

        return configured.Contains(projectKey.Trim(), StringComparer.OrdinalIgnoreCase);
    }
}

public static class JiraWriteDispatchGate
{
    public static bool IsEnabled(
        JiraWriteDispatchOptions options,
        IHostEnvironment environment,
        string? projectKey)
    {
        if (!string.Equals(environment.EnvironmentName, Environments.Staging,
            StringComparison.OrdinalIgnoreCase))
            return false;

        return options.EnableDispatch && options.AllowsProject(projectKey);
    }
}
