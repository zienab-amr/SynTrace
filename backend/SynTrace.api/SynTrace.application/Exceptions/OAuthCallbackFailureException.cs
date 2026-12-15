using SynTrace.Domain.Enums;

namespace SynTrace.Application.Exceptions;

// Only created after a one-time OAuth state has been successfully consumed.
// Never carry a provider response, authorization code, state or token to the browser.
public sealed class OAuthCallbackFailureException(ClientPlatform platform, string reason)
    : Exception("OAuth callback could not be completed.")
{
    public ClientPlatform Platform { get; } = platform;
    public string Reason { get; } = reason;
}
