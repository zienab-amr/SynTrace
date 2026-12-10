using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.Configuration;

namespace SynTrace.Infrastructure.Services.Notifications;

public sealed class FcmPushSender(IConfiguration config, IHttpClientFactory clients)
{
    public const string ClientName = "SynTrace.Fcm";
    private const string TokenEndpoint = "https://oauth2.googleapis.com/token";
    private readonly SemaphoreSlim _gate = new(1, 1);
    private string? _accessToken;
    private DateTimeOffset _expires;
    public sealed record Result(string Outcome, TimeSpan? RetryAfter = null);

    public static bool IsConfigured(IConfiguration config) =>
        config.GetValue<bool>("PushNotifications:Enabled") &&
        !string.IsNullOrWhiteSpace(config["PushNotifications:ProjectId"]) &&
        !string.IsNullOrWhiteSpace(config["PushNotifications:ServiceAccountPath"]);

    // Validate credentials before claiming delivery jobs, so a missing or
    // mismatched deployment secret does not consume every job's retry budget.
    public static bool HasUsableCredential(IConfiguration config)
    {
        if (!IsConfigured(config)) return false;
        try
        {
            var path = config["PushNotifications:ServiceAccountPath"]!;
            var file = new FileInfo(path);
            if (!file.Exists || file.Length is < 1 or > 65536) return false;
            using var account = JsonDocument.Parse(File.ReadAllText(path));
            var root = account.RootElement;
            if (root.GetProperty("type").GetString() != "service_account" ||
                root.GetProperty("project_id").GetString() != config["PushNotifications:ProjectId"] ||
                string.IsNullOrWhiteSpace(root.GetProperty("client_email").GetString())) return false;
            using var rsa = RSA.Create();
            rsa.ImportFromPem(root.GetProperty("private_key").GetString()!);
            return rsa.KeySize >= 2048;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException
            or InvalidOperationException or KeyNotFoundException or ArgumentException or CryptographicException)
        {
            return false;
        }
    }

    public async Task<Result> SendAsync(string token, CancellationToken ct,
        Func<CancellationToken, Task<bool>>? revalidate = null)
    {
        var access = await GetAccessTokenAsync(ct);
        var project = config["PushNotifications:ProjectId"]!;
        using var request = new HttpRequestMessage(HttpMethod.Post,
            "https://fcm.googleapis.com/v1/projects/" + Uri.EscapeDataString(project) + "/messages:send");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", access);
        // No employee, project, company, source, URL, issue key or content in
        // the lock-screen payload. Fetch the authorized inbox after opening.
        request.Content = JsonContent.Create(new { message = new
        {
            token,
            notification = new { title = "SynTrace", body = "Open SynTrace to check your updates." },
            data = new { type = "notificationsChanged" },
            android = new { ttl = "300s", collapse_key = "syntrace_updates" },
            apns = new { headers = new Dictionary<string, string> {
                ["apns-collapse-id"] = "syntrace_updates",
                ["apns-expiration"] = DateTimeOffset.UtcNow.AddMinutes(5).ToUnixTimeSeconds().ToString(CultureInfo.InvariantCulture)
            } }
        } });
        // No external delivery is attempted if the registration or access
        // changed during token acquisition. Let the durable worker re-evaluate.
        if (revalidate is not null && !await revalidate(ct)) return new("retry");
        using var response = await clients.CreateClient(ClientName).SendAsync(request, ct);
        if (response.IsSuccessStatusCode) return new("sent");
        var retry = response.Headers.RetryAfter?.Delta ??
            (response.Headers.RetryAfter?.Date is { } date ? date - DateTimeOffset.UtcNow : null);
        if (response.StatusCode == HttpStatusCode.Unauthorized)
        {
            await _gate.WaitAsync(ct);
            try { _accessToken = null; } finally { _gate.Release(); }
            return new("retry", retry);
        }
        if ((int)response.StatusCode is 429 or >= 500) return new("retry", retry);
        // Only explicit FCM UNREGISTERED retires a device; configuration or
        // malformed-message errors must not erase otherwise valid registrations.
        if (response.StatusCode == HttpStatusCode.NotFound)
        {
            using var body = JsonDocument.Parse(await response.Content.ReadAsStringAsync(ct));
            if (body.RootElement.TryGetProperty("error", out var error) &&
                error.TryGetProperty("details", out var details) && details.ValueKind == JsonValueKind.Array &&
                details.EnumerateArray().Any(d => d.ValueKind == JsonValueKind.Object &&
                    d.TryGetProperty("errorCode", out var code) && code.GetString() == "UNREGISTERED"))
                return new("unregistered");
        }
        return new("failed");
    }

    private async Task<string> GetAccessTokenAsync(CancellationToken ct)
    {
        await _gate.WaitAsync(ct);
        try
        {
            if (_accessToken is not null && _expires > DateTimeOffset.UtcNow.AddMinutes(2))
                return _accessToken;
            if (!HasUsableCredential(config)) throw new InvalidOperationException("Push credential configuration is invalid.");
            using var account = JsonDocument.Parse(await File.ReadAllTextAsync(
                config["PushNotifications:ServiceAccountPath"]!, ct));
            var email = account.RootElement.GetProperty("client_email").GetString();
            var privateKey = account.RootElement.GetProperty("private_key").GetString();
            var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            var unsigned = Base64Url(JsonSerializer.SerializeToUtf8Bytes(new { alg = "RS256", typ = "JWT" })) + "." +
                Base64Url(JsonSerializer.SerializeToUtf8Bytes(new
                {
                    iss = email, scope = "https://www.googleapis.com/auth/firebase.messaging",
                    aud = TokenEndpoint, iat = now, exp = now + 3600
                }));
            using var rsa = RSA.Create();
            rsa.ImportFromPem(privateKey!);
            var jwt = unsigned + "." + Base64Url(rsa.SignData(Encoding.ASCII.GetBytes(unsigned),
                HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
            using var content = new FormUrlEncodedContent(new Dictionary<string, string>
            {
                ["grant_type"] = "urn:ietf:params:oauth:grant-type:jwt-bearer",
                ["assertion"] = jwt
            });
            using var response = await clients.CreateClient(ClientName).PostAsync(TokenEndpoint, content, ct);
            if (!response.IsSuccessStatusCode) throw new InvalidOperationException("Push credential exchange failed.");
            using var result = JsonDocument.Parse(await response.Content.ReadAsStringAsync(ct));
            _accessToken = result.RootElement.GetProperty("access_token").GetString()
                ?? throw new InvalidOperationException("Push credential response is invalid.");
            _expires = DateTimeOffset.UtcNow.AddSeconds(Math.Clamp(result.RootElement.GetProperty("expires_in").GetInt32(), 1, 3600));
            return _accessToken;
        }
        finally { _gate.Release(); }
    }
    private static string Base64Url(byte[] bytes) =>
        Convert.ToBase64String(bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_');
}
