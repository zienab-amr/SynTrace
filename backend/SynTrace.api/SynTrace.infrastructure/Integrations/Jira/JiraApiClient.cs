using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.Jira;
using SynTrace.Domain.Interfaces;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Integrations.Jira;

/// <summary>
/// Calls Jira Cloud (https://api.atlassian.com/ex/jira/{cloudId}/...) on behalf of a stored connection.
/// Handles: token decryption, automatic refresh on 401 (rotating refresh tokens are persisted),
/// and 429 back-off. Tokens never appear in exceptions or logs.
/// </summary>
public sealed class JiraApiClient
{
    private const string ApiBase = "https://api.atlassian.com";
    private const int MaxAttempts = 4;

    private readonly SynTraceDbContext _db;
    private readonly IHttpClientFactory _httpClientFactory;
    private readonly IOptions<JiraOAuthOptions> _options;
    private readonly IJiraOAuthConnectionRepository _repository;
    private readonly IDataProtector _protector;

    public JiraApiClient(
        SynTraceDbContext db,
        IHttpClientFactory httpClientFactory,
        IOptions<JiraOAuthOptions> options,
        IJiraOAuthConnectionRepository repository,
        IDataProtectionProvider dataProtectionProvider)
    {
        _db = db;
        _httpClientFactory = httpClientFactory;
        _options = options;
        _repository = repository;
        // MUST be the same purpose string used by JiraOAuthService when encrypting.
        _protector = dataProtectionProvider.CreateProtector("SynTrace.Integrations.Jira.Tokens.v1");
    }

    /// <param name="pathAndQuery">Path after the site root, e.g. "/rest/api/3/project/search?startAt=0".</param>
    /// <returns>Parsed JSON, or null for an empty body (204). Caller disposes.</returns>
    public async Task<JsonDocument?> SendAsync(
        string connectionId,
        HttpMethod method,
        string pathAndQuery,
        object? body = null,
        CancellationToken cancellationToken = default)
    {
        var connection = await GetConnectionAsync(connectionId, cancellationToken);
        // A consent-linked personal identity can intentionally have no token.
        // Never borrow company credentials for a personal API request.
        if (string.IsNullOrWhiteSpace(connection.EncryptedAccessToken))
            throw new InvalidOperationException("This Jira connection is identity-only and has no personal API credentials.");
        var accessToken = _protector.Unprotect(connection.EncryptedAccessToken);
        var refreshed = false;

        for (var attempt = 1; ; attempt++)
        {
            if (!await _db.Companies.AnyAsync(c => c.CompanyId == connection.CompanyId && c.SuspendedAtUtc == null, cancellationToken))
                throw new InvalidOperationException("Organization integration is suspended.");
            using var response = await SendOnceAsync(connection.CloudId, method, pathAndQuery, body, accessToken, cancellationToken);

            if (response.StatusCode == HttpStatusCode.Unauthorized && !refreshed)
            {
                refreshed = true;
                accessToken = await RefreshAccessTokenAsync(connection, cancellationToken);
                continue;
            }

            if (response.StatusCode == HttpStatusCode.TooManyRequests && attempt < MaxAttempts)
            {
                var delay = response.Headers.RetryAfter?.Delta ?? TimeSpan.FromSeconds(5 * attempt);
                await Task.Delay(delay > TimeSpan.FromSeconds(60) ? TimeSpan.FromSeconds(60) : delay, cancellationToken);
                continue;
            }

            var text = await response.Content.ReadAsStringAsync(cancellationToken);

            if (!response.IsSuccessStatusCode)
            {
                var snippet = text.Length > 500 ? text[..500] : text;
                throw new HttpRequestException(
                    $"Jira API {(int)response.StatusCode} on {method} {pathAndQuery.Split('?')[0]}: {snippet}",
                    null,
                    response.StatusCode);
            }

            return string.IsNullOrWhiteSpace(text) ? null : JsonDocument.Parse(text);
        }
    }

    internal sealed record MutationOutcome(string State, int? HttpStatus = null,
        string? IssueId = null, string? IssueKey = null, string? CommentId = null);

    // Remains disabled until reconciliation, restart recovery, and live
    // validation are implemented. No configuration override or public route.
    internal static bool DurableMutationDispatchReady() => false;

    internal async Task<MutationOutcome> DispatchPreparedStepOnceAsync(
        JiraPreviewStore.ExecutionDispatchPermit permit, CancellationToken ct)
    {
        if (!DurableMutationDispatchReady()) return new("blockedPendingLedger");
        if (!permit.TryConsume()) return new("unknown");
        var claim = permit.Claim;
        var plan = claim.Plan;
        var stepIndex = claim.StepIndex;
        var durableParentIssueId = claim.DurableParentIssueId;
        if (stepIndex < 0 || stepIndex >= plan.Steps.Count) return new("notSent");
        var step = plan.Steps[stepIndex];
        var scope = plan.Authority;
        // Defense in depth: only the exact durable sending attempt is accepted.
        var stepFingerprint = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            JsonSerializer.SerializeToUtf8Bytes(step, new JsonSerializerOptions(JsonSerializerDefaults.Web))));
        if (!await _db.Set<JiraExecutionStep>().AsNoTracking().AnyAsync(r =>
            r.PreviewId == plan.PreviewId && r.Revision == plan.ConfirmedRevision &&
            r.StepIndex == stepIndex && r.State == "sending" && r.AttemptId == claim.AttemptId &&
            r.PlanFingerprint == plan.PlanFingerprint && r.StepFingerprint == stepFingerprint, ct))
            return new("notSent");
        // Never run through SendAsync's automatic refresh/rate-limit retries.
        JiraConnection connection;
        try
        {
            connection = await GetConnectionAsync(scope.PersonalConnectionId, ct);
            if (connection.CompanyId != scope.CompanyId || connection.ConnectedByEmployeeId != scope.EmployeeId ||
                connection.CloudId != scope.CloudId || connection.JiraAccountId != scope.JiraAccountId ||
                connection.JiraConnectionType != SynTrace.Domain.Enums.JiraConnectionType.Employee ||
                string.IsNullOrWhiteSpace(connection.EncryptedAccessToken) ||
                !await _db.Companies.AnyAsync(c => c.CompanyId == scope.CompanyId &&
                    c.SuspendedAtUtc == null, ct))
                return new("notSent");
        }
        catch (InvalidOperationException) { return new("notSent"); }

        object? body = step.Body;
        if (step.ParentStepIndex.HasValue)
        {
            if (string.IsNullOrWhiteSpace(durableParentIssueId) || durableParentIssueId.Length > 64 ||
                !durableParentIssueId.All(char.IsAsciiDigit) || step.Body is null)
                return new("notSent");
            var node = System.Text.Json.Nodes.JsonNode.Parse(step.Body.Value.GetRawText());
            if (node is not System.Text.Json.Nodes.JsonObject obj ||
                obj["fields"] is not System.Text.Json.Nodes.JsonObject fields)
                return new("notSent");
            fields["parent"] = new System.Text.Json.Nodes.JsonObject { ["id"] = durableParentIssueId };
            body = obj;
        }
        else if (durableParentIssueId is not null) return new("notSent");

        string token;
        try { token = _protector.Unprotect(connection.EncryptedAccessToken); }
        catch (System.Security.Cryptography.CryptographicException) { return new("notSent"); }

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(45));
        using var client = _httpClientFactory.CreateClient("SynTrace.JiraMutation");
        using var request = new HttpRequestMessage(new HttpMethod(step.Method),
            $"{ApiBase}/ex/jira/{Uri.EscapeDataString(connection.CloudId)}{step.Path}");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        if (body is not null) request.Content = JsonContent.Create(body);
        ct.ThrowIfCancellationRequested();
        try
        {
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            int code = (int)response.StatusCode;
            // Do not turn ambiguous outcomes into a retry. Even 5xx responses
            // can follow a committed remote mutation.
            if (!response.IsSuccessStatusCode)
                return new(code is 400 or 401 or 403 or 404 or 409 or 422 or 429
                    ? "rejected" : "unknown", code);
            if (step.Operation is not ("create" or "createSubtask" or "comment"))
                return new(code == 204 ? "succeeded" : "unknown", code, step.TargetIssueId, step.TargetIssueKey);
            if (code != 201 || response.Content.Headers.ContentLength is > 65536) return new("unknown", code);
            await using var stream = await response.Content.ReadAsStreamAsync(deadline.Token);
            using var buffer = new MemoryStream();
            var bytes = new byte[4096];
            int read;
            while ((read = await stream.ReadAsync(bytes.AsMemory(), deadline.Token)) > 0)
            {
                if (buffer.Length + read > 65536) return new("unknown", code);
                buffer.Write(bytes, 0, read);
            }
            using var doc = JsonDocument.Parse(buffer.ToArray());
            static string? Text(JsonElement obj, string key) => obj.ValueKind == JsonValueKind.Object &&
                obj.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
            var id = Text(doc.RootElement, "id");
            if (string.IsNullOrWhiteSpace(id) || id.Length > 64 || !id.All(char.IsAsciiDigit))
                return new("unknown", code);
            if (step.Operation == "comment")
                return new("succeeded", code, step.TargetIssueId, step.TargetIssueKey, id);
            var key = Text(doc.RootElement, "key");
            if (key is null || !key.StartsWith(scope.ProjectKey + "-", StringComparison.Ordinal) ||
                key.Length > 64 || key.Length == scope.ProjectKey.Length + 1 ||
                !key[(scope.ProjectKey.Length + 1)..].All(char.IsAsciiDigit))
                return new("unknown", code);
            return new("succeeded", code, id, key);
        }
        catch (Exception ex) when (ex is HttpRequestException or OperationCanceledException or IOException or JsonException)
        {
            // The caller records unknown in the durable ledger; never resend.
            return new("unknown");
        }
    }

    // Scope admission uses the provider's current resource grant, not the
    // scopes in appsettings or an assumed capability of an old access token.
    internal async Task<bool> HasPersonalWriteScopeAsync(string connectionId, string companyId,
        string employeeId, string cloudId, string accountId, CancellationToken ct)
    {
        var connection = await GetConnectionAsync(connectionId, ct);
        if (connection.CompanyId != companyId || connection.ConnectedByEmployeeId != employeeId ||
            connection.CloudId != cloudId || connection.JiraAccountId != accountId ||
            connection.JiraConnectionType != SynTrace.Domain.Enums.JiraConnectionType.Employee ||
            string.IsNullOrWhiteSpace(connection.EncryptedAccessToken))
            return false;
        var token = _protector.Unprotect(connection.EncryptedAccessToken);
        var client = _httpClientFactory.CreateClient();
        for (var attempt = 0; attempt < 2; attempt++)
        {
            if (!await _db.Companies.AnyAsync(c => c.CompanyId == companyId && c.SuspendedAtUtc == null, ct))
                return false;
            using var request = new HttpRequestMessage(HttpMethod.Get,
                "https://api.atlassian.com/oauth/token/accessible-resources");
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
            using var response = await client.SendAsync(request, ct);
            if (response.StatusCode == HttpStatusCode.Unauthorized && attempt == 0)
            {
                token = await RefreshAccessTokenAsync(connection, ct);
                continue;
            }
            if (!response.IsSuccessStatusCode)
                throw new HttpRequestException("Jira resource authorization could not be checked.", null, response.StatusCode);
            var resources = await response.Content.ReadFromJsonAsync<List<JiraAccessibleResourceResponse>>(cancellationToken: ct);
            return resources?.Any(r => r.Id == cloudId && r.Scopes is not null &&
                r.Scopes.Contains("write:jira-work", StringComparer.Ordinal) &&
                r.Scopes.Contains("read:jira-work", StringComparer.Ordinal)) == true;
        }
        return false;
    }

    private async Task<HttpResponseMessage> SendOnceAsync(
        string cloudId, HttpMethod method, string pathAndQuery, object? body, string accessToken, CancellationToken ct)
    {
        var client = _httpClientFactory.CreateClient();
        var request = new HttpRequestMessage(method, $"{ApiBase}/ex/jira/{Uri.EscapeDataString(cloudId)}{pathAndQuery}");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", accessToken);
        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        if (body is not null) request.Content = JsonContent.Create(body);
        return await client.SendAsync(request, ct);
    }

    private async Task<JiraConnection> GetConnectionAsync(string connectionId, CancellationToken ct)
    {
        // Read active credentials afresh; a scoped client must not continue
        // using a cached token after personal disconnect or reauthorization.
        return await _db.JiraConnections.AsNoTracking()
            .SingleOrDefaultAsync(c => c.Id == connectionId && c.status, ct)
            ?? throw new InvalidOperationException("Active Jira connection was not found.");
    }

    private async Task<string> RefreshAccessTokenAsync(JiraConnection connection, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(connection.EncryptedRefreshToken))
        {
            throw new InvalidOperationException(
                "Jira access token expired and no refresh token is stored. " +
                "Add the 'offline_access' scope and reconnect Jira.");
        }

        var refreshToken = _protector.Unprotect(connection.EncryptedRefreshToken);
        var opts = _options.Value;

        var client = _httpClientFactory.CreateClient();
        using var response = await client.PostAsJsonAsync(
            opts.TokenUrl,
            new
            {
                grant_type = "refresh_token",
                client_id = opts.ClientId,
                client_secret = opts.ClientSecret,
                refresh_token = refreshToken
            },
            ct);

        if (!response.IsSuccessStatusCode)
        {
            throw new HttpRequestException(
                $"Jira token refresh failed with status {(int)response.StatusCode}. The user must reconnect Jira.",
                null,
                response.StatusCode);
        }

        var token = await response.Content.ReadFromJsonAsync<JiraOAuthTokenResponse>(cancellationToken: ct);
        if (token is null || string.IsNullOrWhiteSpace(token.AccessToken))
            throw new InvalidOperationException("Jira returned an invalid refresh response.");

        var encAccess = _protector.Protect(token.AccessToken);
        // Atlassian rotates refresh tokens: the new one MUST be stored or the next refresh fails.
        var encRefresh = string.IsNullOrWhiteSpace(token.RefreshToken) ? null : _protector.Protect(token.RefreshToken);

        await _repository.UpdateConnectionTokensAsync(connection.Id, encAccess, encRefresh);

        connection.EncryptedAccessToken = encAccess;
        if (encRefresh is not null) connection.EncryptedRefreshToken = encRefresh;

        return token.AccessToken;
    }
}
