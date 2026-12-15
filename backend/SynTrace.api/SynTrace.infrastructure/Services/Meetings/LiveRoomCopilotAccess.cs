using System.Security.Cryptography;
using System.Text.Json;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Infrastructure.Services.Assistant;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Domain.Entities;
using SynTrace.Infrastructure.Integrations.GitHub;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Meetings;

// Only trusted identities from validated employee JWTs or server-side jobs.
public sealed class LiveRoomCopilotAccess(SynTraceDbContext db, EmployeePermissionReader permissions,
    ProjectIntegrationAccess projects, AssistantAccessContextProvider assistant, AssistantTraceabilityGrant grants)
{
    public async Task<MeetingRoom?> ResolveAsync(string companyId, string employeeId, Guid id, CancellationToken ct)
    {
        var room = await db.MeetingRooms.IgnoreQueryFilters().AsNoTracking()
            .SingleOrDefaultAsync(x => x.Id == id && x.CompanyId == companyId &&
                x.HostEmployeeId == employeeId, ct);
        if (room is null || room.CompanyId != companyId || room.HostEmployeeId != employeeId)
            return null;
        var grants = await permissions.LoadAsync(companyId, employeeId, ct);
        if (grants is null || !grants.Allows(MeetingPermission.ManageLiveSessions) ||
            !grants.Allows(MeetingPermission.UseAgent) || !grants.Allows(MeetingPermission.ReadApproved) ||
            await projects.ReadProjectAsync(companyId, employeeId, room.ProjectId, ct) is null)
            return null;
        return room;
    }

    // Never accept source grants from the room client. Jobs use the same trusted
    // host identity and source checks as interactive requests.
    internal async Task<LiveEvidenceScope> EvidenceAsync(MeetingRoom room, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(System.Data.IsolationLevel.Serializable, ct);
        var company = room.CompanyId;
        var projectId = room.ProjectId;
        var context = await assistant.ReadTrustedScopeAsync(company, room.HostEmployeeId, ct);
        var fingerprint = AssistantHistoryAuthorization.Fingerprint(context);
        var auth = fingerprint is null ? null : context.Scope.FeatureAuthorization;
        var sources = auth?.SourceScopes;
        bool Granted(IReadOnlyList<string>? ids) => ids?.Contains(projectId, StringComparer.Ordinal) == true;
        string? jiraKey = null;
        if (sources?.JiraProjectKeys.Count > 0)
        {
            var link = await (from project in db.Projects.IgnoreQueryFilters().AsNoTracking()
                              join jira in db.JiraProjects.IgnoreQueryFilters().AsNoTracking()
                                  on project.JiraProjectId equals jira.Id
                              where project.CompanyId == company && project.ProjectId == projectId &&
                                  jira.CompanyId == company
                              select new { project.ProjectId, jira.Key }).SingleOrDefaultAsync(ct);
            if (link?.ProjectId == projectId && !string.IsNullOrWhiteSpace(link.Key) &&
                sources.JiraProjectKeys.Contains(link.Key, StringComparer.Ordinal))
                jiraKey = link.Key;
        }
        string[] bindings = [];
        if (sources is not null && Granted(sources.GitHubProjectIds) && sources.GitHubBindingIds.Count > 0)
        {
            var ids = await db.Set<GitHubRepositoryBinding>().AsNoTracking()
                .Where(b => b.CompanyId == company && b.IsActive && b.ProjectId == projectId)
                .Select(b => new { b.ProjectId, b.Id }).ToListAsync(ct);
            bindings = ids.Where(b => b.ProjectId == projectId).Select(b => b.Id)
                .Intersect(sources.GitHubBindingIds, StringComparer.Ordinal).Order(StringComparer.Ordinal).ToArray();
        }
        await tx.CommitAsync(ct);
        bool GitHub(string permission) => bindings.Length > 0 &&
            auth?.EffectivePermissions.Contains(permission, StringComparer.Ordinal) == true;
        var scope = new LiveEvidenceScope(company, room.HostEmployeeId, projectId, jiraKey, bindings,
            GitHub(PermissionKeys.GitHub.ReadActivity), GitHub(PermissionKeys.GitHub.ReadCode),
            Granted(sources?.DocumentationProjectIds), Granted(sources?.RequirementsProjectIds),
            Granted(sources?.MeetingKnowledgeProjectIds), Granted(sources?.MeetingProjectIds), "");
        // Restrict the existing capability to this room's project. A fresh randomized
        // token must never change the evidence fingerprint or invalidate a replay.
        var token = scope.Requirements && auth is not null
            ? grants.Issue(company, room.HostEmployeeId, auth with
            {
                SourceScopes = auth.SourceScopes with { RequirementsProjectIds = [projectId] }
            }) : null;
        return scope with {
            ScopeId = Convert.ToHexString(SHA256.HashData(
                JsonSerializer.SerializeToUtf8Bytes(new { fingerprint, scope }))),
            TraceabilityGrant = token,
            AuthorizationRevision = token is null ? null : auth!.AuthorizationRevision,
            TracePermissions = token is null ? null : auth!.EffectivePermissions.Where(p =>
                p is PermissionKeys.Assistant.Use or PermissionKeys.KnowledgeGraph.Read or PermissionKeys.Requirements.ReadApproved).ToArray()
        };
    }
}

internal sealed record LiveEvidenceScope(string CompanyId, string EmployeeId, string ProjectId,
    string? JiraKey, string[] BindingIds, bool Activity, bool Code, bool Documentation,
    bool Requirements, bool MeetingNotes, bool MeetingHistory, string ScopeId,
    string? TraceabilityGrant = null, string? AuthorizationRevision = null, string[]? TracePermissions = null)
{
    public override string ToString() => "LiveEvidenceScope [redacted]";
}
