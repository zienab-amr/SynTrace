using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using SynTrace.Application.Integrations.Jira;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Integrations.Jira;

public sealed class JiraWebhookRegistrationService : IJiraWebhookRegistrationService
{
    
    private static readonly string[] SupportedEvents =
    {
        "jira:issue_created", "jira:issue_updated", "jira:issue_deleted",
        "comment_created", "comment_updated", "comment_deleted",
        "sprint_created", "sprint_updated", "sprint_deleted", "sprint_started", "sprint_closed",
        "jira:version_released", "jira:version_unreleased", "jira:version_created", "jira:version_moved",
        "jira:version_updated", "jira:version_merged", "jira:version_deleted"
    };

    private readonly JiraApiClient _api;
    private readonly SynTraceDbContext _db;
    private readonly JiraOAuthOptions _options;
    private readonly ILogger<JiraWebhookRegistrationService> _logger;

    public JiraWebhookRegistrationService(
        JiraApiClient api,
        SynTraceDbContext db,
        IOptions<JiraOAuthOptions> options,
        ILogger<JiraWebhookRegistrationService> logger)
    {
        _api = api;
        _db = db;
        _options = options.Value;
        _logger = logger;
    }

    public async Task<JiraWebhookRegistration> RegisterAsync(string connectionId, CancellationToken cancellationToken = default)
    {
        var baseUrl = _options.WebhookBaseUrl.TrimEnd('/');
        if (!Uri.TryCreate(baseUrl, UriKind.Absolute, out var baseUri) || baseUri.Scheme != Uri.UriSchemeHttps)
            throw new InvalidOperationException("Jira WebhookBaseUrl must be a valid HTTPS URL.");

        var connection = await _db.JiraConnections.SingleOrDefaultAsync(c => c.Id == connectionId && c.status, cancellationToken)
            ?? throw new InvalidOperationException("Active Jira connection was not found.");

        // Remove the known previous registration before rotating its callback secret.
        if (connection.WebhookId is { } oldId)
        {
            try
            {
                using var _ = await SendRegistrationRequestAsync(connectionId, HttpMethod.Delete, "/rest/api/3/webhook",
                    new { webhookIds = new[] { oldId } }, cancellationToken);
            }
            catch (InvalidOperationException)
            {
                _logger.LogWarning("Could not delete old Jira webhook {WebhookId}; registration will not continue.", oldId);
                throw;
            }
        }

        // Jira REQUIRES a non-empty, bounded jqlFilter for issue events -> scope it to the project keys.
        var projectKeys = await GetProjectKeysAsync(connectionId, cancellationToken);
        if (projectKeys.Count == 0)
            throw new InvalidOperationException("The Jira site has no projects visible to this account; nothing to subscribe to.");

        var jql = "project in (" + string.Join(",", projectKeys.Select(k => $"\"{k}\"")) + ")";

        var secret = JiraWebhookSecurity.GenerateSecret();
        var callbackUrl = $"{baseUrl}/api/integrations/jira/webhook/{Uri.EscapeDataString(connectionId)}?secret={secret}";

        var body = new
        {
            url = callbackUrl,
            webhooks = new[] { new { events = SupportedEvents, jqlFilter = jql } }
        };

        // A restored/new database may have lost the local webhook ID, while Jira still
        // owns the registration for the previous connection URL. Retry once after a
        // narrowly scoped recovery; never delete registrations for another live tenant.
        var result = await RegisterOnceAsync(connectionId, body, cancellationToken);
        if (result.Id is null && result.ConflictingUrl is { } conflict &&
            await RemoveOrphanedWebhookAsync(connectionId, baseUri, conflict, cancellationToken))
        {
            result = await RegisterOnceAsync(connectionId, body, cancellationToken);
        }

        var webhookId = result.Id ?? throw new InvalidOperationException(
            result.ConflictingUrl is not null
                ? "Jira has a conflicting webhook URL. No unverified registration was removed."
                : "Jira rejected webhook registration. Check the app permissions and supported events.");

        var expires = DateTime.UtcNow.AddDays(30);

        connection.WebhookId = webhookId;
        connection.WebhookSecretHash = JiraWebhookSecurity.Hash(secret);   // only the hash is stored
        connection.WebhookExpiresAt = expires;
        connection.UpdatedAt = DateTime.UtcNow;
        await _db.SaveChangesAsync(cancellationToken);

        _logger.LogInformation("Registered Jira webhook {WebhookId} for connection {ConnectionId} ({Count} projects).",
            webhookId, connectionId, projectKeys.Count);

        return new JiraWebhookRegistration(webhookId, expires);
    }

    private async Task<(long? Id, string? ConflictingUrl)> RegisterOnceAsync(
        string connectionId, object body, CancellationToken ct)
    {
        using var document = await SendRegistrationRequestAsync(connectionId, HttpMethod.Post,
            "/rest/api/3/webhook", body, ct)
            ?? throw new InvalidOperationException("Jira returned an empty webhook registration response.");

        var root = document.RootElement;
        var results = root.ValueKind == JsonValueKind.Array ? root : root.Arr("webhookRegistrationResult");
        if (results is not { } array || array.GetArrayLength() != 1)
            throw new InvalidOperationException("Jira returned an unexpected webhook registration response.");

        var registration = array[0];
        if (registration.Arr("errors") is { } errors && errors.GetArrayLength() > 0)
        {
            const string conflictPrefix = "Only a single URL per user is allowed to be registered via REST API.";
            const string urlMarker = "The currently used URL:";
            foreach (var error in errors.EnumerateArray())
            {
                var message = error.ValueKind == JsonValueKind.String ? error.GetString() : null;
                if (message is null || !message.StartsWith(conflictPrefix, StringComparison.OrdinalIgnoreCase))
                    continue;
                var marker = message.IndexOf(urlMarker, StringComparison.OrdinalIgnoreCase);
                if (marker >= 0)
                    return (null, message[(marker + urlMarker.Length)..].Trim());
            }
            // Provider errors may contain the callback query secret. Do not log or
            // propagate raw response text to the API, maintenance logs or monitoring.
            _logger.LogWarning("Jira rejected webhook registration for connection {ConnectionId}.", connectionId);
            return (null, null);
        }

        if (registration.Long("createdWebhookId") is not long id || id <= 0)
            throw new InvalidOperationException("Jira did not return a valid created webhook ID.");
        return (id, null);
    }

    private async Task<bool> RemoveOrphanedWebhookAsync(
        string connectionId, Uri baseUri, string conflict, CancellationToken ct)
    {
        if (!Uri.TryCreate(conflict, UriKind.Absolute, out var oldUrl) ||
            oldUrl.Scheme != Uri.UriSchemeHttps ||
            !string.Equals(oldUrl.Host, baseUri.Host, StringComparison.OrdinalIgnoreCase) ||
            oldUrl.Port != baseUri.Port || oldUrl.UserInfo.Length != 0 || oldUrl.Fragment.Length != 0)
            return false;

        var prefix = baseUri.AbsolutePath.TrimEnd('/') + "/api/integrations/jira/webhook/";
        if (!oldUrl.AbsolutePath.StartsWith(prefix, StringComparison.Ordinal))
            return false;
        var oldConnectionId = oldUrl.AbsolutePath[prefix.Length..];
        // Exact OAuth callback path only: /admin and arbitrary external URLs are excluded.
        if (!Guid.TryParseExact(oldConnectionId, "D", out _) ||
            string.Equals(oldConnectionId, connectionId, StringComparison.OrdinalIgnoreCase))
            return false;

        // Query across tenants. Any existing connection record (even inactive) is
        // left alone: this recovery is only for a genuinely missing old connection.
        if (await _db.JiraConnections.IgnoreQueryFilters().AnyAsync(c => c.Id == oldConnectionId, ct))
            return false;

        var ids = new HashSet<long>();
        for (var startAt = 0; ;)
        {
            using var doc = await SendRegistrationRequestAsync(connectionId, HttpMethod.Get,
                $"/rest/api/3/webhook?startAt={startAt}&maxResults=100", null, ct);
            if (doc is null || doc.RootElement.Arr("values") is not { } values)
                return false;

            var count = values.GetArrayLength();
            foreach (var item in values.EnumerateArray())
            {
                if (item.Long("id") is long id && id > 0 &&
                    Uri.TryCreate(item.Str("url"), UriKind.Absolute, out var registeredUrl) &&
                    string.Equals(registeredUrl.AbsoluteUri, oldUrl.AbsoluteUri, StringComparison.Ordinal))
                    ids.Add(id);
            }
            if (doc.RootElement.Bool("isLast") == true ||
                (doc.RootElement.Bool("isLast") is null && (count < 100 ||
                    doc.RootElement.Long("total") is long total && startAt + count >= total)))
                break;
            if (count == 0)
                return false;
            startAt += count;
        }

        // Never guess a webhook ID from the response text or delete all app webhooks.
        if (ids.Count == 0 ||
            await _db.JiraConnections.IgnoreQueryFilters().AnyAsync(c =>
                c.Id == oldConnectionId || (c.WebhookId.HasValue && ids.Contains(c.WebhookId.Value)), ct) ||
            !await _db.JiraConnections.IgnoreQueryFilters().AnyAsync(c => c.Id == connectionId && c.status, ct))
            return false;

        using var deleteResponse = await SendRegistrationRequestAsync(connectionId, HttpMethod.Delete,
            "/rest/api/3/webhook", new { webhookIds = ids.ToArray() }, ct);
        _logger.LogInformation("Removed {Count} orphaned Jira OAuth webhooks for missing connection {OldConnectionId}.",
            ids.Count, oldConnectionId);
        return true;
    }

    private async Task<JsonDocument?> SendRegistrationRequestAsync(
        string connectionId, HttpMethod method, string path, object? body, CancellationToken ct)
    {
        try
        {
            return await _api.SendAsync(connectionId, method, path, body, ct);
        }
        catch (HttpRequestException ex)
        {
            // Jira may echo the secret-bearing callback URL in its error response.
            // Keep only the status; deliberately do not retain the original exception.
            _logger.LogWarning("Jira webhook management request {Method} failed with HTTP status {StatusCode}.",
                method.Method, ex.StatusCode);
            throw new InvalidOperationException("Jira webhook management request failed.");
        }
    }

    public async Task<bool> RefreshAsync(string connectionId, CancellationToken cancellationToken = default)
    {
        var connection = await _db.JiraConnections.SingleOrDefaultAsync(c => c.Id == connectionId && c.status, cancellationToken);
        if (connection?.WebhookId is not { } webhookId) return false;

        // PUT /webhook/refresh silently ignores unknown ids, so first confirm Jira still has this webhook.
        if (!await WebhookExistsAsync(connectionId, webhookId, cancellationToken)) return false;

        using var doc = await _api.SendAsync(connectionId, HttpMethod.Put, "/rest/api/3/webhook/refresh",
            new { webhookIds = new[] { webhookId } }, cancellationToken);

        var expires = DateTime.UtcNow.AddDays(30);
        if (doc is not null && JiraJson.ParseDate(doc.RootElement.Str("expirationDate")) is { } parsed)
            expires = parsed.UtcDateTime;

        connection.WebhookExpiresAt = expires;
        connection.UpdatedAt = DateTime.UtcNow;
        await _db.SaveChangesAsync(cancellationToken);
        return true;
    }

    private async Task<bool> WebhookExistsAsync(string connectionId, long webhookId, CancellationToken ct)
    {
        var startAt = 0;
        while (true)
        {
            using var doc = await _api.SendAsync(connectionId, HttpMethod.Get,
                $"/rest/api/3/webhook?startAt={startAt}&maxResults=100", cancellationToken: ct);
            if (doc is null) return false;

            var values = doc.RootElement.Arr("values");
            if (values is null) return false;

            var count = 0;
            foreach (var v in values.Value.EnumerateArray())
            {
                count++;
                if (v.Long("id") == webhookId) return true;
            }

            if (doc.RootElement.Bool("isLast") != false || count == 0) return false;
            startAt += count;
        }
    }

    private async Task<List<string>> GetProjectKeysAsync(string connectionId, CancellationToken ct)
    {
        var keys = new List<string>();
        var startAt = 0;
        while (true)
        {
            using var doc = await _api.SendAsync(connectionId, HttpMethod.Get,
                $"/rest/api/3/project/search?startAt={startAt}&maxResults=50", cancellationToken: ct);
            if (doc is null) break;

            var count = 0;
            if (doc.RootElement.Arr("values") is { } values)
            {
                foreach (var p in values.EnumerateArray())
                {
                    count++;
                    if (p.Str("key") is { } key) keys.Add(key);
                }
            }

            if (doc.RootElement.Bool("isLast") != false || count == 0) break;
            startAt += count;
        }
        return keys;
    }
}
