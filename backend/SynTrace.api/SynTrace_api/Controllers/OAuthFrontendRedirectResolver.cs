using SynTrace.Domain.Enums;

namespace SynTrace_api.Controllers;

// Only server-configured destinations are accepted. Never trust a callback's platform or URL.
internal static class OAuthFrontendRedirectResolver
{
    internal static bool TryParsePlatform(string? value, out ClientPlatform platform)
    {
        platform = ClientPlatform.Flutter;
        if (value is null || string.Equals(value, "flutter", StringComparison.OrdinalIgnoreCase)) return true;
        if (string.Equals(value, "react", StringComparison.OrdinalIgnoreCase))
        {
            platform = ClientPlatform.React;
            return true;
        }
        return false;
    }

    internal static string? Resolve(IConfiguration configuration, IntegrationProvider provider, ClientPlatform platform)
    {
        if (!Enum.IsDefined(platform) || !Enum.IsDefined(provider)) return null;
        var section = provider switch
        {
            IntegrationProvider.Jira => "JiraOAuth",
            IntegrationProvider.GitHub => "GithubOAuth",
            _ => null
        };
        if (section is null) return null;

        var destination = configuration[$"OAuthFrontendRedirects:{platform}:{provider}"];
        if (string.IsNullOrWhiteSpace(destination) && platform == ClientPlatform.Flutter)
            destination = configuration[$"{section}:FrontendRedirectUri"];

        if (!Uri.TryCreate(destination, UriKind.Absolute, out var uri) ||
            !(uri.Scheme == Uri.UriSchemeHttps || (uri.Scheme == Uri.UriSchemeHttp && uri.IsLoopback)) ||
            !string.IsNullOrEmpty(uri.UserInfo) || !string.IsNullOrEmpty(uri.Fragment))
            return null;
        return uri.AbsoluteUri;
    }
}
