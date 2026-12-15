using System.Data;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    private sealed record JiraLinkScope(Scope Scope, TraceableRequirementDTO Requirement,
        string ConnectionId, string JiraProjectExternalId);

    private async Task<JiraLinkScope> ReadJiraLinkScopeAsync(string projectId, Guid requirementId,
        bool write, CancellationToken ct)
    {
        if (requirementId == Guid.Empty)
            throw new RequestFailureException(400, "A valid requirement ID is required.");
        var scope = await ReadScopeAsync(projectId, null, ct);
        if (!scope.ReadJira || (write && !scope.EditRequirements))
            throw new RequestFailureException(403, "Requirement Jira linking access is restricted.");
        var requirement = await Visible(scope).SingleOrDefaultAsync(r => r.RequirementId == requirementId, ct)
            ?? throw new RequestFailureException(404, "Published requirement not found.");
        if (write && requirement.SourceKind == KnowledgeSourceKind.MeetingNotes)
        {
            var grants = await permissions.LoadAsync(scope.CompanyId, employee.EmployeeId, ct);
            if (grants is null || !grants.Allows(MeetingPermission.Edit) ||
                !MeetingOperationPolicy.CanReview(grants.Permissions))
                throw new RequestFailureException(403, "Meeting review permission is required.");
        }

        var connection = await db.JiraConnections.AsNoTracking().Where(c =>
                c.CompanyId == scope.CompanyId && c.status && c.JiraConnectionType == JiraConnectionType.Company)
            .Select(c => new { c.Id, c.LastSyncedAt }).SingleOrDefaultAsync(ct);
        if (connection is null || connection.LastSyncedAt is null)
            throw new RequestFailureException(409, "Connect and synchronize the company Jira account first.");
        var jiraProject = await db.JiraProjects.IgnoreQueryFilters().AsNoTracking().Where(j =>
                j.CompanyId == scope.CompanyId && j.Id == scope.JiraProjectId)
            .Select(j => j.ExternalId).SingleOrDefaultAsync(ct);
        if (jiraProject is null)
            throw new RequestFailureException(409, "Map this project to a synchronized Jira project first.");
        return new(scope, requirement, connection.Id, jiraProject);
    }

    private IQueryable<JiraIssue> Issues(JiraLinkScope s) =>
        db.JiraIssues.IgnoreQueryFilters().AsNoTracking().Where(i =>
            i.CompanyId == s.Scope.CompanyId && i.ProjectExternalId == s.JiraProjectExternalId);

    private IQueryable<RequirementJiraLink> Links(JiraLinkScope s) =>
        db.Set<RequirementJiraLink>().Where(l => l.CompanyId == s.Scope.CompanyId &&
            l.ProjectId == s.Scope.ProjectId && l.SourceId == s.Requirement.SourceId &&
            l.RequirementId == s.Requirement.RequirementId && l.ConnectionId == s.ConnectionId);

    private static RequirementJiraLinkDTO ToLinkDTO(RequirementJiraLink l, JiraIssue i, JiraLinkScope s) =>
        new(l.Id, l.RequirementId, l.EvidenceId, l.SourceVersion, i.Key, i.Summary, i.IssueType,
            i.Status, i.StatusCategory, l.EvidenceId == s.Requirement.EvidenceId ? "confirmed" : "needsReview",
            l.CreatedAtUtc, s.Scope.ReadEmployees ? l.CreatedByEmployeeId : null);

    public async Task<RequirementJiraLinksPageDTO> ListJiraLinksAsync(string projectId,
        Guid requirementId, int offset, int limit, CancellationToken ct)
    {
        if (offset < 0 || offset > int.MaxValue - 100 || limit is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid pagination.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadJiraLinkScopeAsync(projectId, requirementId, false, ct);
        var query = from l in Links(s).AsNoTracking()
                    join i in Issues(s) on new { Id = l.JiraIssueId, ExternalId = l.IssueExternalId }
                        equals new { i.Id, i.ExternalId }
                    select new { Link = l, Issue = i };
        var total = await query.CountAsync(ct);
        var rows = await query.OrderByDescending(r => r.Link.CreatedAtUtc).ThenBy(r => r.Link.Id)
            .Skip(offset).Take(limit).ToListAsync(ct);
        var items = rows.Select(r => ToLinkDTO(r.Link, r.Issue, s)).ToArray();
        await tx.CommitAsync(ct);
        var next = offset + items.Length;
        return new(items, offset, limit, total, next < total && items.Length > 0 ? next : null);
    }

    public async Task<RequirementJiraLinkDTO> LinkJiraAsync(string projectId, Guid requirementId,
        LinkRequirementJiraRequest request, CancellationToken ct)
    {
        if (request.ExpectedEvidenceId == Guid.Empty || string.IsNullOrWhiteSpace(request.IssueKey) ||
            request.IssueKey.Length > 64 || request.IssueKey.Any(char.IsControl))
            throw new RequestFailureException(400, "A valid issue key and expected evidence ID are required.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadJiraLinkScopeAsync(projectId, requirementId, true, ct);
        if (s.Requirement.EvidenceId != request.ExpectedEvidenceId)
            throw new RequestFailureException(409, "The published requirement changed. Refresh and review the new version.");
        var key = request.IssueKey.Trim().ToUpperInvariant();
        var issue = await Issues(s).SingleOrDefaultAsync(i => i.Key == key, ct)
            ?? throw new RequestFailureException(404, "Jira issue not found in this mapped project.");
        var id = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            s.Scope.CompanyId, s.Scope.ProjectId, s.Requirement.SourceId, requirementId,
            s.ConnectionId, issue.Id, issue.ExternalId, s.Requirement.EvidenceId
        })));
        var existing = await Links(s).SingleOrDefaultAsync(l => l.Id == id, ct);
        if (existing is not null)
        {
            await tx.CommitAsync(ct);
            return ToLinkDTO(existing, issue, s);
        }
        var link = new RequirementJiraLink
        {
            Id = id, CompanyId = s.Scope.CompanyId, ProjectId = s.Scope.ProjectId,
            SourceId = s.Requirement.SourceId, RequirementId = requirementId,
            EvidenceId = s.Requirement.EvidenceId, SourceVersion = s.Requirement.SourceVersion,
            ConnectionId = s.ConnectionId, JiraIssueId = issue.Id, IssueExternalId = issue.ExternalId,
            CreatedByEmployeeId = employee.EmployeeId, CreatedAtUtc = DateTime.UtcNow
        };
        db.Set<RequirementJiraLink>().Add(link);
        AuthorizationAudit.StageDelta(db, s.Scope.CompanyId, employee.EmployeeId,
            "Traceability.JiraLinkCreated", "Requirement", requirementId.ToString(), [], [id]);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return ToLinkDTO(link, issue, s);
    }

    public async Task UnlinkJiraAsync(string projectId, Guid requirementId, string linkId,
        Guid expectedEvidenceId, CancellationToken ct)
    {
        if (linkId.Length != 64 || !linkId.All(Uri.IsHexDigit) || expectedEvidenceId == Guid.Empty)
            throw new RequestFailureException(400, "Invalid link or evidence ID.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadJiraLinkScopeAsync(projectId, requirementId, true, ct);
        if (s.Requirement.EvidenceId != expectedEvidenceId)
            throw new RequestFailureException(409, "The published requirement changed. Refresh and retry.");
        var link = await Links(s).SingleOrDefaultAsync(l => l.Id == linkId &&
            Issues(s).Any(i => i.Id == l.JiraIssueId && i.ExternalId == l.IssueExternalId), ct);
        if (link is null)
            throw new RequestFailureException(404, "Jira link not found.");
        db.Set<RequirementJiraLink>().Remove(link);
        AuthorizationAudit.StageDelta(db, s.Scope.CompanyId, employee.EmployeeId,
            "Traceability.JiraLinkRemoved", "Requirement", requirementId.ToString(), [link.Id], []);
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
    }
}
