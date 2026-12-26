using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using Microsoft.AspNetCore.Authentication;
using Microsoft.Extensions.Options;

namespace SynTrace.Api.Authorization;

// Dedicated, opt-in operator scheme; normal employee JWTs are never accepted.
// Provision each high-entropy operator secret outside the application. Store
// only its SHA-256 digest in trusted server config. Not a browser login scheme.
public sealed class PlatformOperatorAuthenticationHandler(
    IOptionsMonitor<AuthenticationSchemeOptions> options, ILoggerFactory logger,
    UrlEncoder encoder, IConfiguration configuration, PlatformBrowserSessions browser)
    : AuthenticationHandler<AuthenticationSchemeOptions>(options, logger, encoder)
{
    public const string SchemeName = "PlatformOperator";
    public const string PolicyName = "PlatformAdministration";
    public const string OperatorClaim = "syntrace_platform_operator";

    protected override Task<AuthenticateResult> HandleAuthenticateAsync()
    {
        var values = Request.Headers.Authorization;
        // Browser sessions are accepted only by this dedicated platform scheme.
        // A normal employee bearer token cannot be combined with a platform cookie.
        if (values.Count == 0)
        {
            var session = browser.Authenticate(Request);
            if (session is null)
                return Task.FromResult(AuthenticateResult.NoResult());
            if (!PlatformBrowserSessions.IsSafeMethod(Request.Method) && !browser.IsTrustedMutation(Request))
                return Failed();
            var principal = new ClaimsPrincipal(new ClaimsIdentity(
                [new Claim(OperatorClaim, session.OperatorId)], SchemeName));
            return Task.FromResult(AuthenticateResult.Success(new AuthenticationTicket(principal, SchemeName)));
        }
        if (values.Count != 1 || values[0] is not { } header ||
            !header.StartsWith("Platform ", StringComparison.Ordinal))
            return Task.FromResult(AuthenticateResult.NoResult());

        // The machine credential is a reusable high-privilege bearer secret.
        // Fail closed on HTTP even if HTTPS redirection is unavailable.
        // Forwarded HTTPS is accepted only through the configured trusted proxy.
        if (!Request.IsHttps || Request.Cookies.ContainsKey(PlatformBrowserSessions.CookieName))
            return Failed();

        var credential = header["Platform ".Length..];
        var split = credential.IndexOf('.');
        if (!configuration.GetValue<bool>("PlatformAdministration:Enabled") ||
            split is < 1 or > 64 || credential.Length > 256)
            return Failed();
        var id = credential[..split];
        var secret = credential[(split + 1)..];
        if (!id.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '-') ||
            secret.Length is < 43 or > 128 ||
            !secret.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '-'))
            return Failed();

        var expected = configuration[$"PlatformAdministration:Operators:{id}:KeySha256"];
        if (expected is not { Length: 64 } || !expected.All(Uri.IsHexDigit))
            return Failed();
        var supplied = SHA256.HashData(Encoding.UTF8.GetBytes(secret));
        if (!CryptographicOperations.FixedTimeEquals(supplied, Convert.FromHexString(expected)))
            return Failed();
        var identity = new ClaimsIdentity([new Claim(OperatorClaim, id.ToLowerInvariant())], SchemeName);
        return Task.FromResult(AuthenticateResult.Success(new AuthenticationTicket(
            new ClaimsPrincipal(identity), SchemeName)));
    }

    private static Task<AuthenticateResult> Failed() =>
        Task.FromResult(AuthenticateResult.Fail("Platform authentication failed."));
}
