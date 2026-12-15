using Microsoft.Extensions.Hosting;

namespace SynTrace.Infrastructure.Options;

public sealed class MeetingPublicationOptions
{
    public const string SectionName = "MeetingPublication";

    // External Jira writes must be explicitly enabled for a Staging deployment.
    public bool EnableJiraDispatch { get; set; }
}

public static class MeetingPublicationDispatchGate
{
    public static bool IsEnabled(
        AiServiceOptions ai,
        MeetingPublicationOptions publication,
        IHostEnvironment environment)
    {
        if (!string.Equals(environment.EnvironmentName, Environments.Staging, StringComparison.OrdinalIgnoreCase))
            return false;

        if (!publication.EnableJiraDispatch || !ai.EnableMeetingContract ||
            string.IsNullOrWhiteSpace(ai.ApiKey) ||
            !Uri.TryCreate(ai.BaseUrl, UriKind.Absolute, out var aiEndpoint) ||
            aiEndpoint.Scheme is not ("http" or "https"))
            return false;

        return true;
    }
}
