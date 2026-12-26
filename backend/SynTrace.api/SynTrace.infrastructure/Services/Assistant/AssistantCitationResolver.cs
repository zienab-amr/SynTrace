using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Assistant;

/// <summary>
/// Enrich only original citations that can be resolved in the authorized SQL
/// projection. Never use model-provided titles, repository names or line ranges
/// without evidence. The caller holds the answer authorization transaction.
/// </summary>
internal sealed class AssistantCitationResolver(SynTraceDbContext db)
{
    private static readonly Regex LineRange = new(@"^#L([1-9][0-9]*)(?:-L([1-9][0-9]*))?$",
        RegexOptions.CultureInvariant, TimeSpan.FromMilliseconds(100));

    public async Task<AssistantAnswer> ResolveAsync(string company, AssistantProjectScope scope,
        AssistantAnswer answer, CancellationToken ct)
    {
        if (scope.FeatureAuthorization is not { ContractVersion: 1 } auth)
            return answer with { Links = [] };
        bool Has(string key) => auth.EffectivePermissions.Contains(key, StringComparer.Ordinal);
        var scopes = auth.SourceScopes;
        var links = new List<AssistantLink>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var raw = (answer.Links ?? []).Take(100).Where(l => l is not null).ToArray();

        var jiraSite = Has(PermissionKeys.Jira.Read) && scopes.JiraProjectKeys.Count > 0
            ? await db.JiraConnections.AsNoTracking().Where(c => c.CompanyId == company &&
                c.status && c.JiraConnectionType == JiraConnectionType.Company)
                .Select(c => c.SiteUrl).SingleOrDefaultAsync(ct) : null;

        var bindingIds = scopes.GitHubBindingIds.ToArray();
        var projectIds = scopes.GitHubProjectIds.ToArray();
        var bindings = await (from b in db.Set<GitHubRepositoryBinding>().AsNoTracking()
            join c in db.Set<GitHubConnection>().AsNoTracking() on b.CompanyId equals c.CompanyId
            join s in db.Set<GitHubRepositorySync>().AsNoTracking() on b.Id equals s.BindingId
            where b.CompanyId == company && b.IsActive && c.IsActive && !c.IsSuspended &&
                b.InstallationId == c.InstallationId && !s.Revoked &&
                bindingIds.Contains(b.Id) && projectIds.Contains(b.ProjectId)
            select b).ToListAsync(ct);
        bindings = bindings.Where(b => bindingIds.Contains(b.Id, StringComparer.Ordinal) &&
            projectIds.Contains(b.ProjectId, StringComparer.Ordinal)).ToList();

        foreach (var link in raw)
        {
            ct.ThrowIfCancellationRequested();
            if (!SafeUri(link.Url, out var uri) || string.IsNullOrWhiteSpace(link.Key) ||
                link.Key.Length > 2048 || link.Key.Any(char.IsControl))
                continue;
            AssistantLink? verified = null;
            if (string.Equals(uri.Host, "github.com", StringComparison.OrdinalIgnoreCase))
            {
                var path = uri.AbsolutePath.Trim('/').Split('/');
                if (path.Length < 4 || uri.Port != 443 || uri.Query.Length != 0) continue;
                var repository = Uri.UnescapeDataString(path[0]) + "/" + Uri.UnescapeDataString(path[1]);
                var candidates = bindings.Where(b => string.Equals(b.FullName, repository,
                    StringComparison.OrdinalIgnoreCase)).ToArray();
                if (candidates.Length != 1) continue;
                var binding = candidates[0];
                if (path[2] == "commit" && path.Length == 4 && Has(PermissionKeys.GitHub.ReadActivity) &&
                    IsSha(path[3]) && uri.Fragment.Length == 0)
                    verified = await ReadActivityAsync(binding, link, "commit", path[3], ct);
                else if (path[2] == "pull" && path.Length == 4 && Has(PermissionKeys.GitHub.ReadActivity) &&
                    long.TryParse(path[3], NumberStyles.None, CultureInfo.InvariantCulture, out var number) &&
                    number > 0 && uri.Fragment.Length == 0)
                    verified = await ReadActivityAsync(binding, link, "pull_request",
                        number.ToString(CultureInfo.InvariantCulture), ct);
                else if (path[2] == "blob" && path.Length >= 5 && Has(PermissionKeys.GitHub.ReadCode) && IsSha(path[3]))
                    verified = await ReadFileAsync(binding, link, uri, path, ct);
            }
            else if (SafeUri(jiraSite, out var site) && uri.Port == site.Port &&
                string.Equals(uri.Host, site.Host, StringComparison.OrdinalIgnoreCase) &&
                uri.Query.Length == 0 && uri.Fragment.Length == 0)
            {
                var prefix = site.AbsolutePath.TrimEnd('/') + "/browse/";
                if (!uri.AbsolutePath.StartsWith(prefix, StringComparison.Ordinal)) continue;
                var key = Uri.UnescapeDataString(uri.AbsolutePath[prefix.Length..]);
                if (key.Length is < 1 or > 64 || key.Contains('/') ||
                    !string.Equals(link.Key, key, StringComparison.OrdinalIgnoreCase)) continue;
                var allowed = scopes.JiraProjectKeys.ToArray();
                var candidates = await db.JiraIssues.IgnoreQueryFilters().AsNoTracking()
                    .Where(i => i.CompanyId == company && i.Key == key &&
                        i.ProjectKey != null && allowed.Contains(i.ProjectKey))
                    .Select(i => new { i.Key, i.ProjectKey, i.Summary, i.SourceUpdatedAt })
                    .Take(2).ToListAsync(ct);
                if (candidates.Count == 1 && allowed.Contains(candidates[0].ProjectKey!, StringComparer.Ordinal) &&
                    string.Equals(candidates[0].Key, key, StringComparison.Ordinal))
                {
                    var issue = candidates[0];
                    verified = new AssistantLink(issue.Key, site.AbsoluteUri.TrimEnd('/') + "/browse/" + Uri.EscapeDataString(issue.Key))
                    {
                        SourceType = "jira_issue", Title = CleanTitle(issue.Summary),
                        SourceUpdatedAt = issue.SourceUpdatedAt is { } stamp
                            ? new DateTimeOffset(DateTime.SpecifyKind(stamp, DateTimeKind.Utc)) : null
                    };
                }
            }
            if (verified is not null && seen.Add(verified.Url)) links.Add(verified);
        }
        return answer with { Links = links };
    }

    private async Task<AssistantLink?> ReadActivityAsync(GitHubRepositoryBinding binding,
        AssistantLink link, string kind, string entityId, CancellationToken ct)
    {
        var json = await db.Set<GitHubSyncedItem>().AsNoTracking()
            .Where(i => i.BindingId == binding.Id && i.Kind == kind && i.EntityId == entityId)
            .Select(i => i.PayloadJson).SingleOrDefaultAsync(ct);
        if (json is null) return null;
        try
        {
            using var doc = JsonDocument.Parse(json);
            var row = doc.RootElement;
            if (!SafeUri(String(row, "url"), out var source) || !SafeUri(link.Url, out var requested) ||
                !SameUrl(source, requested)) return null;
            var commit = kind == "commit";
            var sha = commit ? String(row, "sha") : String(row, "headSha");
            return new AssistantLink(link.Key, source.AbsoluteUri)
            {
                SourceType = commit ? "github_commit" : "github_pull_request",
                Title = CleanTitle(String(row, commit ? "message" : "title")),
                Repository = binding.FullName, CommitSha = IsSha(sha) ? sha : null,
                SourceUpdatedAt = Date(row, commit ? "commitDate" : "updatedAt")
            };
        }
        catch (JsonException) { return null; }
    }

    private async Task<AssistantLink?> ReadFileAsync(GitHubRepositoryBinding binding,
        AssistantLink link, Uri uri, string[] parts, CancellationToken ct)
    {
        var path = string.Join("/", parts.Skip(4).Select(Uri.UnescapeDataString));
        if (path.Length is < 1 or > 2048 || path.Any(char.IsControl)) return null;
        var id = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(path))).ToLowerInvariant();
        var json = await db.Set<GitHubSyncedItem>().AsNoTracking()
            .Where(i => i.BindingId == binding.Id && i.Kind == "file" && i.EntityId == id)
            .Select(i => i.PayloadJson).SingleOrDefaultAsync(ct);
        if (json is null) return null;
        try
        {
            using var doc = JsonDocument.Parse(json);
            var row = doc.RootElement;
            if (!string.Equals(String(row, "path"), path, StringComparison.Ordinal) ||
                !string.Equals(String(row, "headSha"), parts[3], StringComparison.Ordinal) ||
                !SafeUri(String(row, "url"), out var source) ||
                !string.Equals(source.GetLeftPart(UriPartial.Path), uri.GetLeftPart(UriPartial.Path),
                    StringComparison.Ordinal)) return null;
            int? start = null, end = null;
            if (uri.Fragment.Length != 0)
            {
                var match = LineRange.Match(uri.Fragment);
                if (!match.Success || !int.TryParse(match.Groups[1].Value, out var first)) return null;
                var last = first;
                if (match.Groups[2].Success && !int.TryParse(match.Groups[2].Value, out last)) return null;
                if (!row.TryGetProperty("endLine", out var count) || !count.TryGetInt32(out var max) ||
                    first > last || last > max) return null;
                start = first; end = last;
            }
            return new AssistantLink(link.Key, source.GetLeftPart(UriPartial.Path) + uri.Fragment)
            {
                SourceType = "github_file", Title = path, Repository = binding.FullName,
                CommitSha = parts[3], FilePath = path, StartLine = start, EndLine = end
            };
        }
        catch (JsonException) { return null; }
    }

    private static bool SafeUri(string? value, out Uri uri)
    {
        uri = null!;
        if (string.IsNullOrWhiteSpace(value) || value.Length > 4096 || value.Any(char.IsControl) ||
            !Uri.TryCreate(value, UriKind.Absolute, out var parsed) ||
            parsed.Scheme != Uri.UriSchemeHttps || parsed.UserInfo.Length != 0) return false;
        uri = parsed;
        return true;
    }

    private static bool SameUrl(Uri a, Uri b) =>
        string.Equals(a.AbsoluteUri, b.AbsoluteUri, StringComparison.Ordinal);
    private static bool IsSha(string? value) => value is { Length: 40 or 64 } && value.All(Uri.IsHexDigit);
    private static string? String(JsonElement row, string key) =>
        row.ValueKind == JsonValueKind.Object && row.TryGetProperty(key, out var v) &&
        v.ValueKind == JsonValueKind.String ? v.GetString() : null;
    private static DateTimeOffset? Date(JsonElement row, string key) =>
        DateTimeOffset.TryParse(String(row, key), CultureInfo.InvariantCulture,
            DateTimeStyles.AssumeUniversal, out var date) ? date.ToUniversalTime() : null;
    private static string? CleanTitle(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var clean = string.Join(" ", value.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        clean = new string(clean.Where(c => !char.IsControl(c)).ToArray());
        return clean.Length == 0 ? null : clean.Length <= 300 ? clean : clean[..300];
    }
}
