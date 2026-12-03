using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Identity;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Options;

namespace SynTrace.Api.Authorization;

// A separately provisioned operator credential and a mandatory authenticator code
// establish an opaque, server-owned browser session. No employee JWT or machine key
// is accepted here. Sessions are intentionally invalidated on process restart.
public sealed class PlatformBrowserSessions(IConfiguration configuration) : IDisposable
{
    public const string CookieName = "__Secure-SynTracePlatform";
    public const string CookiePath = "/api/platform";
    public const string MutationHeader = "X-SynTrace-Platform";
    private static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(30);
    private static readonly PasswordHasher<string> Passwords = new(
        Options.Create(new PasswordHasherOptions { IterationCount = 210_000 }));
    private readonly MemoryCache _sessions = new(new MemoryCacheOptions { SizeLimit = 4096 });
    private readonly ConcurrentDictionary<string, LoginState> _attempts = new(StringComparer.Ordinal);

    public sealed record Session(string OperatorId, string CredentialRevision, DateTimeOffset ExpiresAtUtc);
    public sealed record LoginResult(string Token, Session Session);
    private sealed record Credential(string Hash, byte[] Seed, string Revision);
    private sealed class LoginState
    {
        public DateTimeOffset WindowStart;
        public int Attempts;
        public long LastTotpStep = -1;
        public string? Revision;
    }

    public bool IsEnabled => configuration.GetValue<bool>("PlatformAdministration:Enabled") &&
        configuration.GetValue<bool>("PlatformAdministration:Browser:Enabled") &&
        TrustedOrigin() is not null;

    public static bool IsSafeMethod(string method) =>
        HttpMethods.IsGet(method) || HttpMethods.IsHead(method) || HttpMethods.IsOptions(method);

    private string? TrustedOrigin()
    {
        var origin = configuration["PlatformAdministration:Browser:Origin"];
        return Uri.TryCreate(origin, UriKind.Absolute, out var uri) &&
            uri.Scheme == Uri.UriSchemeHttps && string.IsNullOrEmpty(uri.UserInfo) &&
            string.Equals(origin, uri.GetLeftPart(UriPartial.Authority), StringComparison.Ordinal)
            ? origin : null;
    }

    // Explicit origin and a non-simple header are required even for login/logout.
    // Cross-origin browsers cannot use the admin cookie through generic API CORS.
    public bool IsTrustedMutation(HttpRequest request)
    {
        var origin = TrustedOrigin();
        return IsEnabled && request.IsHttps && origin is not null &&
            request.Headers.Origin.Count == 1 &&
            string.Equals(request.Headers.Origin[0], origin, StringComparison.Ordinal) &&
            request.Headers[MutationHeader].Count == 1 &&
            request.Headers[MutationHeader][0] == "1";
    }

    private Credential? ReadCredential(string id)
    {
        if (!IsEnabled || id.Length is < 1 or > 64 ||
            !id.All(c => char.IsAsciiLetterOrDigit(c) || c is '_' or '-') ||
            !string.Equals(id, id.ToLowerInvariant(), StringComparison.Ordinal))
            return null;
        var prefix = $"PlatformAdministration:Browser:Operators:{id}";
        var hash = configuration[$"{prefix}:PasswordHash"];
        var seed = configuration[$"{prefix}:TotpSeedBase64"];
        if (hash is null || hash.Length > 512 || seed is null || seed.Length > 256 ||
            !configuration.GetValue<bool>($"{prefix}:Enabled"))
            return null;
        try
        {
            var bytes = Convert.FromBase64String(seed);
            if (bytes.Length is < 20 or > 64) return null;
            return new Credential(hash, bytes, Convert.ToHexString(
                SHA256.HashData(Encoding.UTF8.GetBytes(hash + ":" + seed))));
        }
        catch (FormatException) { return null; }
    }

    public LoginResult? Login(string operatorId, string password, string code)
    {
        var id = operatorId.Trim().ToLowerInvariant();
        if (password.Length is < 16 or > 256 || code.Length != 6 || !code.All(char.IsAsciiDigit))
            return null;
        var credential = ReadCredential(id);
        if (credential is null) return null;
        var state = _attempts.GetOrAdd(id, _ => new LoginState());
        lock (state)
        {
            var now = DateTimeOffset.UtcNow;
            if (state.Revision != credential.Revision)
            {
                state.Revision = credential.Revision;
                state.LastTotpStep = -1;
                state.Attempts = 0;
                state.WindowStart = now;
            }
            if (now - state.WindowStart >= TimeSpan.FromMinutes(5))
            {
                state.WindowStart = now;
                state.Attempts = 0;
            }
            // Per-operator budget, independent of the requesting IP.
            if (state.Attempts >= 5) return null;
            state.Attempts++;

            try
            {
                // Require a current ASP.NET Identity V3 hash with the configured
                // minimum work factor; reject older hashes instead of downgrading.
                if (Passwords.VerifyHashedPassword(id, credential.Hash, password) != PasswordVerificationResult.Success)
                    return null;
            }
            catch (FormatException) { return null; }
            catch (ArgumentException) { return null; }

            var step = now.ToUnixTimeSeconds() / 30;
            long acceptedStep = -1;
            for (var candidate = step - 1; candidate <= step + 1; candidate++)
            {
                if (candidate > state.LastTotpStep && MatchesTotp(credential.Seed, code, candidate))
                    acceptedStep = candidate;
            }
            if (acceptedStep < 0) return null;

            state.LastTotpStep = acceptedStep;
            state.Attempts = 0;
            var token = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
            var session = new Session(id, credential.Revision, now.Add(Lifetime));
            _sessions.Set(TokenKey(token), session, new MemoryCacheEntryOptions
            {
                AbsoluteExpiration = session.ExpiresAtUtc, Size = 1
            });
            return new LoginResult(token, session);
        }
    }

    // RFC 6238, 6 digits, SHA-1, 30-second time step. The accepted time step
    // cannot be reused for this operator in this running instance.
    private static bool MatchesTotp(byte[] seed, string code, long step)
    {
        Span<byte> counter = stackalloc byte[8];
        BinaryPrimitives.WriteInt64BigEndian(counter, step);
        var digest = HMACSHA1.HashData(seed, counter);
        var offset = digest[^1] & 15;
        var value = BinaryPrimitives.ReadInt32BigEndian(digest.AsSpan(offset, 4)) & int.MaxValue;
        var expected = (value % 1_000_000).ToString("D6", CultureInfo.InvariantCulture);
        return CryptographicOperations.FixedTimeEquals(Encoding.ASCII.GetBytes(expected), Encoding.ASCII.GetBytes(code));
    }

    private static string TokenKey(string token) =>
        Convert.ToHexString(SHA256.HashData(Encoding.ASCII.GetBytes(token)));

    private static string? ReadToken(HttpRequest request) =>
        request.Cookies.TryGetValue(CookieName, out var token) && token.Length == 64 &&
        token.All(Uri.IsHexDigit) ? token : null;

    public Session? Authenticate(HttpRequest request)
    {
        if (!IsEnabled || !request.IsHttps) return null;
        var token = ReadToken(request);
        if (token is null || !_sessions.TryGetValue<Session>(TokenKey(token), out var session) ||
            session is null || session.ExpiresAtUtc <= DateTimeOffset.UtcNow)
            return null;
        var current = ReadCredential(session.OperatorId);
        if (current is null || !string.Equals(current.Revision, session.CredentialRevision, StringComparison.Ordinal))
        {
            _sessions.Remove(TokenKey(token));
            return null;
        }
        return session;
    }

    public void Revoke(HttpRequest request)
    {
        var token = ReadToken(request);
        if (token is not null) _sessions.Remove(TokenKey(token));
    }

    public static CookieOptions Cookie(DateTimeOffset? expires = null) => new()
    {
        HttpOnly = true, Secure = true, SameSite = SameSiteMode.Strict,
        Path = CookiePath, IsEssential = true, Expires = expires
    };

    public void Dispose() => _sessions.Dispose();
}
