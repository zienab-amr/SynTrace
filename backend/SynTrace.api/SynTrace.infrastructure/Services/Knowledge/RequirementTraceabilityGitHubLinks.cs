using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    private sealed record GitHubLinkScope(Scope Scope, TraceableRequirementDTO Requirement,
        bool ReadActivity, bool ReadCode);
    private sealed class GitHubItem
    {
        public required GitHubRepositoryBinding Binding { get; init; }
        public required GitHubSyncedItem Item { get; init; }
    }

    private async Task<GitHubLinkScope> ReadGitHubScopeAsync(string projectId, Guid requirementId,
        bool write, CancellationToken ct)
    {
        if (requirementId == Guid.Empty)
            throw new RequestFailureException(400, "A valid requirement ID is required.");
        var scope = await ReadScopeAsync(projectId, null, ct);
        var grants = await permissions.LoadAsync(scope.CompanyId, employee.EmployeeId, ct);
        var activity = grants?.Allows(PermissionKeys.GitHub.ReadActivity) == true;
        var code = grants?.Allows(PermissionKeys.GitHub.ReadCode) == true;
        if ((!activity && !code) || (write && !scope.EditRequirements))
            throw new RequestFailureException(403, "Requirement GitHub linking access is restricted.");
        var requirement = await Visible(scope).SingleOrDefaultAsync(r => r.RequirementId == requirementId, ct)
            ?? throw new RequestFailureException(404, "Published requirement not found.");
        if (write && requirement.SourceKind == KnowledgeSourceKind.MeetingNotes &&
            (grants is null || !grants.Allows(MeetingPermission.Edit) ||
                !MeetingOperationPolicy.CanReview(grants.Permissions)))
            throw new RequestFailureException(403, "Meeting review permission is required.");
        return new(scope, requirement, activity, code);
    }

    private IQueryable<GitHubItem> GitHubItems(GitHubLinkScope s) =>
        from b in db.Set<GitHubRepositoryBinding>().AsNoTracking()
        join c in db.Set<GitHubConnection>().AsNoTracking() on b.CompanyId equals c.CompanyId
        join sync in db.Set<GitHubRepositorySync>().AsNoTracking() on b.Id equals sync.BindingId
        join item in db.Set<GitHubSyncedItem>().AsNoTracking() on b.Id equals item.BindingId
        where b.CompanyId == s.Scope.CompanyId && b.ProjectId == s.Scope.ProjectId && b.IsActive &&
            c.IsActive && !c.IsSuspended && c.InstallationId == b.InstallationId && !sync.Revoked &&
            sync.LastSuccessAtUtc != null &&
            ((s.ReadActivity && (item.Kind == "commit" || item.Kind == "pull_request")) ||
             (s.ReadCode && item.Kind == "file"))
        select new GitHubItem { Binding = b, Item = item };

    private IQueryable<RequirementGitHubLink> GitHubLinks(GitHubLinkScope s) =>
        db.Set<RequirementGitHubLink>().Where(l => l.CompanyId == s.Scope.CompanyId &&
            l.ProjectId == s.Scope.ProjectId && l.SourceId == s.Requirement.SourceId &&
            l.RequirementId == s.Requirement.RequirementId);

    private static RequirementGitHubLinkDTO GitHubDTO(RequirementGitHubLink l, GitHubItem g, GitHubLinkScope s)
    {
        using var doc = JsonDocument.Parse(g.Item.PayloadJson);
        var data = doc.RootElement;
        string? Text(string key) => data.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String
            ? v.GetString() : null;
        string? label = g.Item.Kind switch
        {
            "commit" => Text("message"), "pull_request" => Text("title"), "file" => Text("path"), _ => null
        };
        if (label is { Length: > 500 }) label = label[..500];
        string[]? files = null;
        bool? incomplete = null;
        if (s.ReadCode && (g.Item.Kind is "commit" or "pull_request"))
        {
            if (data.TryGetProperty("files", out var f) && f.ValueKind == JsonValueKind.Array)
            {
                files = f.EnumerateArray().Where(x => x.ValueKind == JsonValueKind.Object &&
                    x.TryGetProperty("path", out var path) && path.ValueKind == JsonValueKind.String)
                    .Select(x => x.GetProperty("path").GetString()!).Distinct(StringComparer.Ordinal).Take(100).ToArray();
                incomplete = f.GetArrayLength() > files.Length ||
                    !data.TryGetProperty("filesMayBeIncomplete", out var flag) || flag.ValueKind != JsonValueKind.False;
            }
        }

        // Never return raw payload, code contents or PR bodies. The underlying
        // synchronized URL was constructed by the existing GitHub integration.
        var url = Text("url");
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) ||
            uri.Scheme != "https" || !string.Equals(uri.Host, "github.com", StringComparison.OrdinalIgnoreCase))
            url = null;
        var confirmed = l.EvidenceId == s.Requirement.EvidenceId &&
            l.GitHubSourceVersion == g.Item.SourceVersion;
        return new(l.Id, l.RequirementId, l.EvidenceId, l.SourceVersion, g.Binding.Id,
            g.Binding.RepositoryId, g.Binding.FullName, g.Item.Kind, g.Item.EntityId,
            l.GitHubSourceVersion, g.Item.SourceVersion, confirmed ? "confirmed" : "needsReview",
            label, Text("state"), Text("mergedAt"), url, files, incomplete,
            l.CreatedAtUtc, s.Scope.ReadEmployees ? l.CreatedByEmployeeId : null);
    }

    public async Task<RequirementGitHubLinksPageDTO> ListGitHubLinksAsync(string projectId,
        Guid requirementId, int offset, int limit, CancellationToken ct)
    {
        if (offset < 0 || offset > int.MaxValue - 100 || limit is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid pagination.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadGitHubScopeAsync(projectId, requirementId, false, ct);
        var query = from l in GitHubLinks(s).AsNoTracking()
                    join g in GitHubItems(s) on new { l.BindingId, l.RepositoryId, l.Kind, l.EntityId }
                        equals new { BindingId = g.Binding.Id, g.Binding.RepositoryId, g.Item.Kind, g.Item.EntityId }
                    select new { Link = l, GitHub = g };
        var total = await query.CountAsync(ct);
        var rows = await query.OrderByDescending(r => r.Link.CreatedAtUtc).ThenBy(r => r.Link.Id)
            .Skip(offset).Take(limit).ToListAsync(ct);
        var items = rows.Select(r => GitHubDTO(r.Link, r.GitHub, s)).ToArray();
        await tx.CommitAsync(ct);
        var next = offset + items.Length;
        return new(items, offset, limit, total, items.Length > 0 && next < total ? next : null);
    }

    public async Task<RequirementGitHubLinkDTO> LinkGitHubAsync(string projectId,
        Guid requirementId, LinkRequirementGitHubRequest request, CancellationToken ct)
    {
        if (request.ExpectedEvidenceId == Guid.Empty || request.ExpectedGitHubSourceVersion <= 0 ||
            request.Kind is not ("commit" or "pull_request" or "file") ||
            string.IsNullOrWhiteSpace(request.BindingId) || request.BindingId.Length > 64 ||
            string.IsNullOrWhiteSpace(request.EntityId) || request.EntityId.Length > 128 ||
            request.BindingId.Any(char.IsControl) || request.EntityId.Any(char.IsControl))
            throw new RequestFailureException(400, "Invalid GitHub link or revision.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadGitHubScopeAsync(projectId, requirementId, true, ct);
        if (s.Requirement.EvidenceId != request.ExpectedEvidenceId)
            throw new RequestFailureException(409, "The published requirement changed. Refresh and review.");
        var g = await GitHubItems(s).SingleOrDefaultAsync(x => x.Binding.Id == request.BindingId &&
            x.Item.Kind == request.Kind && x.Item.EntityId == request.EntityId, ct);
        if (g is null || g.Binding.Id != request.BindingId || g.Item.Kind != request.Kind ||
            g.Item.EntityId != request.EntityId)
            throw new RequestFailureException(404, "Authorized synchronized GitHub item not found.");
        if (g.Item.SourceVersion != request.ExpectedGitHubSourceVersion)
            throw new RequestFailureException(409, "The GitHub item changed. Refresh and review.");
        var id = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            s.Scope.CompanyId, s.Scope.ProjectId, s.Requirement.SourceId, requirementId,
            s.Requirement.EvidenceId, g.Binding.Id, g.Binding.RepositoryId, g.Item.Kind,
            g.Item.EntityId, g.Item.SourceVersion
        })));
        var existing = await GitHubLinks(s).SingleOrDefaultAsync(l => l.Id == id, ct);
        if (existing is not null)
        {
            await tx.CommitAsync(ct);
            return GitHubDTO(existing, g, s);
        }
        var link = new RequirementGitHubLink
        {
            Id = id, CompanyId = s.Scope.CompanyId, ProjectId = s.Scope.ProjectId,
            SourceId = s.Requirement.SourceId, RequirementId = requirementId,
            EvidenceId = s.Requirement.EvidenceId, SourceVersion = s.Requirement.SourceVersion,
            BindingId = g.Binding.Id, RepositoryId = g.Binding.RepositoryId, Kind = g.Item.Kind,
            EntityId = g.Item.EntityId, GitHubSourceVersion = g.Item.SourceVersion,
            CreatedByEmployeeId = employee.EmployeeId, CreatedAtUtc = DateTime.UtcNow
        };
        db.Set<RequirementGitHubLink>().Add(link);
        AuthorizationAudit.StageDelta(db, s.Scope.CompanyId, employee.EmployeeId,
            "Traceability.GitHubLinkCreated", "Requirement", requirementId.ToString(), [], [id]);
        var result = GitHubDTO(link, g, s);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return result;
    }

    public async Task UnlinkGitHubAsync(string projectId, Guid requirementId, string linkId,
        Guid expectedEvidenceId, CancellationToken ct)
    {
        if (linkId.Length != 64 || !linkId.All(Uri.IsHexDigit) || expectedEvidenceId == Guid.Empty)
            throw new RequestFailureException(400, "Invalid link or evidence ID.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadGitHubScopeAsync(projectId, requirementId, true, ct);
        if (s.Requirement.EvidenceId != expectedEvidenceId)
            throw new RequestFailureException(409, "The published requirement changed. Refresh and retry.");
        var link = await GitHubLinks(s).SingleOrDefaultAsync(l => l.Id == linkId &&
            GitHubItems(s).Any(g => g.Binding.Id == l.BindingId && g.Binding.RepositoryId == l.RepositoryId &&
                g.Item.Kind == l.Kind && g.Item.EntityId == l.EntityId), ct);
        if (link is null) throw new RequestFailureException(404, "GitHub link not found.");
        db.Set<RequirementGitHubLink>().Remove(link);
        AuthorizationAudit.StageDelta(db, s.Scope.CompanyId, employee.EmployeeId,
            "Traceability.GitHubLinkRemoved", "Requirement", requirementId.ToString(), [link.Id], []);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
    }
}
