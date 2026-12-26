using Microsoft.AspNetCore.WebUtilities;
using SynTrace.Domain.Enums;

namespace SynTrace_api.Controllers;

// Only server-configured destinations are accepted. Never trust a callback's platform or URL.
internal static class OAuthFrontendRedirectResolver
{
    internal static bool TryParsePlatform(string? value, out ClientPlatform platform)
    {
        platform = ClientPlatform.Flutter;
        switch (value?.Trim().ToLowerInvariant())
        {
            case null:
            case "flutter":
                return true;
            case "react":
                platform = ClientPlatform.React;
                return true;
            case "flutter-mobile":
            case "fluttermobile":
            case "mobile":
                platform = ClientPlatform.FlutterMobile;
                return true;
            case "flutter-web":
            case "flutterweb":
                platform = ClientPlatform.FlutterWeb;
                return true;
            default:
                return false;
        }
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
        // Retain the existing Flutter web deployment and old callers. Native
        // clients must have their own explicitly configured HTTPS app link.
        if (string.IsNullOrWhiteSpace(destination) && platform == ClientPlatform.FlutterWeb)
            destination = configuration[$"OAuthFrontendRedirects:Flutter:{provider}"];
        if (string.IsNullOrWhiteSpace(destination) &&
            platform is ClientPlatform.Flutter or ClientPlatform.FlutterWeb)
            destination = configuration[$"{section}:FrontendRedirectUri"];

        if (!Uri.TryCreate(destination, UriKind.Absolute, out var uri) ||
            !(uri.Scheme == Uri.UriSchemeHttps ||
              (platform != ClientPlatform.FlutterMobile && uri.Scheme == Uri.UriSchemeHttp && uri.IsLoopback)) ||
            !string.IsNullOrEmpty(uri.UserInfo) || !string.IsNullOrEmpty(uri.Fragment))
            return null;

        // Prevent preconfigured query parameters from overriding server results.
        var query = QueryHelpers.ParseQuery(uri.Query);
        if (query.Keys.Any(k => new[] { "status", "reason", "pendingId", "completionId",
                "code", "state", "access_token", "refresh_token" }.Contains(k, StringComparer.OrdinalIgnoreCase)))
            return null;
        return uri.AbsoluteUri;
    }

    internal static string ProviderErrorStatus(string error) =>
        string.Equals(error, "access_denied", StringComparison.OrdinalIgnoreCase) ||
        string.Equals(error, "user_cancelled", StringComparison.OrdinalIgnoreCase) ||
        string.Equals(error, "user_canceled", StringComparison.OrdinalIgnoreCase)
            ? "cancelled" : "failed";

    internal static string ResultUrl(string destination, string status, string? reason = null,
        string? pendingId = null, string? completionId = null)
    {
        var values = new Dictionary<string, string?> { ["status"] = status };
        if (reason is not null) values["reason"] = reason;
        if (pendingId is not null) values["pendingId"] = pendingId;
        if (completionId is not null) values["completionId"] = completionId;
        return QueryHelpers.AddQueryString(destination, values);
    }
}
