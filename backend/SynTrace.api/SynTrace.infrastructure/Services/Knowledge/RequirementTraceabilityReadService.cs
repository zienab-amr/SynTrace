using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Knowledge;

// Phase 1: the authoritative SQL requirement evidence catalog. No inferred
// requirement-to-issue links, no invented coverage, no dependency on Neo4j.
public sealed partial class RequirementTraceabilityReadService(SynTraceDbContext db,
    ICurrentTenant tenant, ICurrentEmployee employee, EmployeePermissionReader permissions)
{
    public async Task<TraceableRequirementPageDTO> ListAsync(RequirementTraceabilityQuery filter,
        CancellationToken ct)
    {
        if (filter.Offset < 0 || filter.Offset > int.MaxValue - 100 || filter.Limit is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid pagination.");
        if (filter.SourceKind is not (null or KnowledgeSourceKind.Requirements or KnowledgeSourceKind.MeetingNotes))
            throw new RequestFailureException(400, "Unsupported requirement source kind.");
        if (filter.Search is { Length: > 200 })
            throw new RequestFailureException(400, "Search is too long.");

        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var scope = await ReadScopeAsync(filter.ProjectId, filter.SourceKind, ct);
        var rows = Visible(scope);
        if (filter.SourceKind is { } kind)
            rows = rows.Where(r => r.SourceKind == kind);
        if (!string.IsNullOrWhiteSpace(filter.Search))
        {
            var term = filter.Search.Trim();
            rows = rows.Where(r => r.Requirement.Contains(term) || r.SourceTitle.Contains(term));
        }

        var total = await rows.CountAsync(ct);
        var items = await rows.OrderByDescending(r => r.ApprovedAtUtc)
            .ThenBy(r => r.RequirementId).Skip(filter.Offset).Take(filter.Limit).ToListAsync(ct);
        await tx.CommitAsync(ct);
        var next = filter.Offset + items.Count;
        return new(items, filter.Offset, filter.Limit, total, next < total && items.Count > 0 ? next : null);
    }

    public async Task<TraceableRequirementDTO> DetailAsync(string projectId, Guid requirementId,
        CancellationToken ct)
    {
        if (requirementId == Guid.Empty)
            throw new RequestFailureException(400, "A valid requirement ID is required.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var scope = await ReadScopeAsync(projectId, null, ct);
        var row = await Visible(scope).SingleOrDefaultAsync(r => r.RequirementId == requirementId, ct)
            ?? throw new RequestFailureException(404, "Published requirement not found.");
        await tx.CommitAsync(ct);
        return row;
    }

    // History is available only for a currently visible, published requirement.
    // A withdrawn source, unlinked scope, or retired requirement cannot be used
    // to retrieve old evidence through this endpoint.
    public async Task<TraceableRequirementPageDTO> HistoryAsync(string projectId, Guid requirementId,
        int offset, int limit, CancellationToken ct)
    {
        if (requirementId == Guid.Empty || offset < 0 || offset > int.MaxValue - 100 || limit is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid requirement ID or pagination.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var scope = await ReadScopeAsync(projectId, null, ct);
        var current = await Visible(scope).SingleOrDefaultAsync(r => r.RequirementId == requirementId, ct)
            ?? throw new RequestFailureException(404, "Published requirement not found.");
        var history = Visible(scope, currentOnly: false)
            .Where(r => r.SourceId == current.SourceId && r.RequirementId == requirementId &&
                r.SourceVersion <= current.SourceVersion);
        var total = await history.CountAsync(ct);
        var items = await history.OrderByDescending(r => r.SourceVersion).ThenBy(r => r.EvidenceId)
            .Skip(offset).Take(limit).ToListAsync(ct);
        await tx.CommitAsync(ct);
        var next = offset + items.Count;
        return new(items, offset, limit, total, next < total && items.Count > 0 ? next : null);
    }

    private sealed record Scope(string CompanyId, string ProjectId, string ClientId,
        bool ReadMeetings, bool ReadRequirements, bool ReadEmployees, bool ReadJira, bool EditRequirements, string? JiraProjectId,
        string ActorId);

    private Task<Scope> ReadScopeAsync(string projectId, KnowledgeSourceKind? kind, CancellationToken ct) =>
        ReadScopeForAsync(tenant.CompanyId, employee.EmployeeId, projectId, kind, ct);

    // Explicit identities are only passed from the authenticated user boundary or
    // the trusted internal assistant service after server-side authorization.
    private async Task<Scope> ReadScopeForAsync(string company, string actor, string projectId,
        KnowledgeSourceKind? kind, CancellationToken ct, string? assistantAuthorizationRevision = null)
    {
        if (string.IsNullOrWhiteSpace(projectId) || projectId.Length > 450 || projectId.Any(char.IsControl))
            throw new RequestFailureException(400, "A valid projectId is required.");
        var grants = await permissions.LoadAsync(company, actor, ct);
        if (assistantAuthorizationRevision is not null)
        {
            if (grants is null || !grants.Allows(PermissionKeys.Assistant.Use))
                throw new RequestFailureException(403, "Assistant traceability access is restricted.");
            if (!string.Equals(CurrentPermissionsResponseDTO.From(grants).Revision,
                    assistantAuthorizationRevision, StringComparison.Ordinal))
                throw new RequestFailureException(409, "Assistant authorization changed. Start a new authorized request.");
        }
        if (grants is null || !grants.Allows(PermissionKeys.Projects.Read) ||
            !grants.Allows(PermissionKeys.KnowledgeGraph.Read))
            throw new RequestFailureException(403, "Traceability access is restricted.");
        var readRequirements = grants.Allows(PermissionKeys.Requirements.ReadApproved);
        var readMeetings = readRequirements && grants.Allows(MeetingPermission.ReadApproved);
        if (!readRequirements || (kind == KnowledgeSourceKind.MeetingNotes && !readMeetings))
            throw new RequestFailureException(403, "The required approved source permission is missing.");

        var all = grants.Allows(PermissionKeys.Projects.AccessAll);
        var project = await db.Projects.IgnoreQueryFilters().AsNoTracking()
            .Where(p => p.CompanyId == company && p.ProjectId == projectId &&
                (all || p.EmployeeProjects.Any(m => m.CompanyId == company && m.EmployeeId == actor)))
            .Select(p => new { p.CompanyId, p.ProjectId, p.ClientId, p.JiraProjectId }).SingleOrDefaultAsync(ct);
        if (project is null || project.CompanyId != company || project.ProjectId != projectId)
            throw new RequestFailureException(404, "Project not found.");
        return new(company, project.ProjectId, project.ClientId, readMeetings, readRequirements,
            grants.Allows(PermissionKeys.Employees.Read),
            grants.Allows(PermissionKeys.Jira.Read) && grants.Allows(PermissionKeys.Tasks.Read),
            grants.Allows(PermissionKeys.Requirements.Edit) && grants.Allows(PermissionKeys.Requirements.Approve),
            project.JiraProjectId, actor);
    }

    private IQueryable<TraceableRequirementDTO> Visible(Scope scope, bool currentOnly = true) =>
        from source in db.Set<KnowledgeSource>().AsNoTracking()
        join version in db.Set<KnowledgeSourceVersion>().AsNoTracking()
            on source.Id equals version.SourceId
        join evidence in db.Set<KnowledgeEvidence>().AsNoTracking()
            on new { version.SourceId, version.Number } equals new { evidence.SourceId, Number = evidence.Version }
        where source.CompanyId == scope.CompanyId && source.ProjectId == scope.ProjectId &&
            source.ClientId == scope.ClientId && !source.Withdrawn &&
            db.Clients.IgnoreQueryFilters().Any(c => c.CompanyId == scope.CompanyId && c.ClientId == source.ClientId) &&
            source.PublishedVersion.HasValue &&
            (currentOnly ? source.PublishedVersion == version.Number :
                version.Number <= source.PublishedVersion && evidence.RequirementIdentityId != null) &&
            version.Status == KnowledgeSourceStatus.Published &&
            evidence.Kind == KnowledgeEvidenceKind.Requirement && evidence.Decision == KnowledgeEvidenceDecision.Approved &&
            ((scope.ReadRequirements && source.Kind == KnowledgeSourceKind.Requirements) ||
             (scope.ReadMeetings && source.Kind == KnowledgeSourceKind.MeetingNotes))
        select new TraceableRequirementDTO
        {
            RequirementId = evidence.RequirementIdentityId ?? evidence.Id, EvidenceId = evidence.Id,
            ProjectId = scope.ProjectId,
            SourceId = source.Id, SourceVersion = version.Number, SourceKind = source.Kind,
            SourceTitle = version.Title, Requirement = evidence.Text, Quote = evidence.Quote,
            QuoteOffset = evidence.QuoteOffset, SourceCreatedAtUtc = version.CreatedAtUtc,
            MeetingAtUtc = version.MeetingAtUtc, ApprovedAtUtc = version.ReviewedAtUtc,
            ApprovedByEmployeeId = scope.ReadEmployees ? version.ReviewedByEmployeeId : null
        };
}
