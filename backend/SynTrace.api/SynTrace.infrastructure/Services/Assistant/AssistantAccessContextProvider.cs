using System.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.AspNetCore.Http;
using SynTrace.Infrastructure.Identity;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Services.Authorization;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Services.Assistant;

/// <summary>Infrastructure adapter for the assistant access policy and personal provider identity lookup.</summary>
public sealed class AssistantAccessContextProvider(
    AssistantProjectAccess projectAccess,
    SynTraceDbContext db,
    IOptions<AiServiceOptions> options,
    IEffectivePermissionService effectivePermissions,
    IEmployeeIdentityLookupRepository identities,
    EmployeePermissionReader permissionReader,
    IHttpContextAccessor httpContextAccessor) : IAssistantAccessContextProvider
{
    public async Task<AssistantAccessContext> GetForCurrentEmployeeAsync(
        string companyId, string employeeId, CancellationToken ct)
    {
        // Resolve all source scopes against one consistent database view.
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var access = await ReadCurrentAsync(companyId, employeeId, ct);
        await tx.CommitAsync(ct);
        return access;
    }

    public Task<AssistantAnswer> ResolveCitationsAsync(string companyId, AssistantProjectScope scope,
        AssistantAnswer answer, CancellationToken ct) =>
        new AssistantCitationResolver(db).ResolveAsync(companyId, scope, answer, ct);

    public async Task<bool> CommitIfCurrentAsync(string companyId, string employeeId,
        string expectedFingerprint, Func<CancellationToken, Task> persist, CancellationToken ct)
    {
        // Hold authorization read locks only for the final check and SQL commit,
        // never across the LLM request. Use the same scoped DbContext as UnitOfWork.
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var current = await ReadCurrentAsync(companyId, employeeId, ct);
        if (!string.Equals(AssistantHistoryAuthorization.Fingerprint(current),
                expectedFingerprint, StringComparison.Ordinal))
            return false;

        await persist(ct);
        await tx.CommitAsync(ct);
        return true;
    }

    private async Task<AssistantAccessContext> ReadCurrentAsync(
        string companyId, string employeeId, CancellationToken ct)
    {
        // The scoped resolver authenticates the caller, but may hold a request-old
        // grant snapshot. It is NOT the source of authority for this revalidation.
        var caller = await effectivePermissions.ResolveCurrentAsync(ct);
        if (caller is null ||
            !string.Equals(caller.CompanyId, companyId, StringComparison.Ordinal) ||
            !string.Equals(caller.EmployeeId, employeeId, StringComparison.Ordinal))
            return new AssistantAccessContext(new([], []), null, false);

        // HTTP authentication validates the JWT at request start only. An
        // SSE request can outlive logout, refresh rotation or session revocation.
        // Keep this check inside the same transaction as the fresh source scope.
        var identity = JwtSessionValidator.ReadIdentity(httpContextAccessor.HttpContext?.User);
        if (identity is null || identity.CompanyId != companyId || identity.EmployeeId != employeeId ||
            !await JwtSessionValidator.IsActiveAsync(db, identity, ct))
            return new AssistantAccessContext(new([], []), null, false);

        return await ReadTrustedScopeAsync(companyId, employeeId, ct);
    }

    // Infrastructure-only entry for persisted pending jobs. The caller must load
    // the company/employee from the owned SQL row, never from a client payload.
    // Caller holds the short serializable transaction through the guarded write.
    internal async Task<AssistantAccessContext> ReadTrustedScopeAsync(
        string companyId, string employeeId, CancellationToken ct)
    {
        var snapshot = await permissionReader.LoadAsync(companyId, employeeId, ct);
        if (snapshot is null ||
            !string.Equals(snapshot.CompanyId, companyId, StringComparison.Ordinal) ||
            !string.Equals(snapshot.EmployeeId, employeeId, StringComparison.Ordinal) ||
            !snapshot.Allows(PermissionKeys.Assistant.Use) ||
            !snapshot.Allows(PermissionKeys.Projects.Read))
            return new AssistantAccessContext(new([], []), null, false);

        var resourceScope = await projectAccess.GetScopeAsync(companyId, employeeId, ct);
        var canReadJira = snapshot.Allows(PermissionKeys.Jira.Read);
        // Legacy shared scopes remain conservative for compatibility. They no longer
        // decide admission: the deployed AI enforces featureAuthorization v1 per source.
        var canReadAllKnowledge = snapshot.Allows(PermissionKeys.Documentation.ReadApproved) &&
            snapshot.Allows(PermissionKeys.Requirements.ReadApproved) &&
            snapshot.Allows(MeetingPermission.ReadApproved);
        // GitHub activity and code also share a single legacy binding scope.
        var canReadGitHub = canReadAllKnowledge &&
            snapshot.Allows(PermissionKeys.GitHub.ReadActivity) &&
            snapshot.Allows(PermissionKeys.GitHub.ReadCode);
        var projectSourcesEnabled = options.Value.EnableSynTraceProjectScope || options.Value.EnableMeetingContract;
        var canReadAnyGitHub = projectSourcesEnabled &&
            (snapshot.Allows(PermissionKeys.GitHub.ReadActivity) ||
             snapshot.Allows(PermissionKeys.GitHub.ReadCode));

        var jiraKeys = canReadJira ? resourceScope.JiraKeys : Array.Empty<string>();
        var sharedProjects = canReadAllKnowledge ? resourceScope.SynTraceProjectIds : Array.Empty<string>();
        var grants = MeetingPermission.All.Where(snapshot.Allows).ToHashSet(StringComparer.Ordinal);
        var meetingScope = jiraKeys.Concat(grants.Contains(MeetingPermission.ReadApproved)
            ? resourceScope.SynTraceProjectIds : Array.Empty<string>())
            .Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        var scope = new AssistantProjectScope(jiraKeys, sharedProjects)
        {
            AuthorizedMeetingProjectIds = meetingScope,
            MeetingPermissions = options.Value.EnableMeetingContract ? MeetingAssistantPermissions.From(grants) : null
        };
        var employee = await db.Employees.AsNoTracking()
            .Where(e => e.Id == employeeId && e.CompanyId == companyId)
            .Select(e => new { e.FirstName, e.LastName })
            .SingleOrDefaultAsync(ct);
        if (employee is not null)
        {
            var name = string.Join(" ", new[] { employee.FirstName, employee.LastName }
                .Where(part => !string.IsNullOrWhiteSpace(part))).Trim();
            scope = scope with { EmployeeDisplayName = name.Length <= 300 ? name : name[..300] };
        }

        var identity = await identities.GetEmployeeIdentityAsync(companyId, employeeId, ct);
        if (identity is null)
            return new AssistantAccessContext(new([], []), null, false);

        var jiraAccountId = canReadJira ? identity.JiraAccountId : null;
        var githubBindings = !canReadAnyGitHub ? Array.Empty<string>() : await (from binding in db.Set<GitHubRepositoryBinding>().AsNoTracking()
            join connection in db.Set<GitHubConnection>().AsNoTracking() on binding.CompanyId equals connection.CompanyId
            join state in db.Set<GitHubRepositorySync>().AsNoTracking() on binding.Id equals state.BindingId
            where binding.CompanyId == companyId && resourceScope.SynTraceProjectIds.Contains(binding.ProjectId) &&
                binding.IsActive && connection.InstallationId == binding.InstallationId &&
                connection.IsActive && !connection.IsSuspended && !state.Revoked
            orderby binding.Id
            select binding.Id).ToArrayAsync(ct);
        scope = scope with { GitHubUserId = canReadGitHub ? identity.GitHubUserId : null,
            GitHubLogin = canReadGitHub ? identity.GitHubLogin : null,
            AllowedGitHubBindingIds = canReadGitHub ? githubBindings : Array.Empty<string>() };

        // The deployed AI uses these independent server-owned grants and scopes.
        // Keep the legacy fields fail-closed; no need to widen an old consumer's scope.
        var permissionState = CurrentPermissionsResponseDTO.From(snapshot);
        IReadOnlyList<string> KnowledgeProjects(string permission) =>
            projectSourcesEnabled && snapshot.Allows(permission)
                ? resourceScope.SynTraceProjectIds : Array.Empty<string>();
        var sourceScopes = new AssistantSourceScopes(
            JiraProjectKeys: jiraKeys,
            DocumentationProjectIds: KnowledgeProjects(PermissionKeys.Documentation.ReadApproved),
            RequirementsProjectIds: KnowledgeProjects(PermissionKeys.Requirements.ReadApproved),
            MeetingKnowledgeProjectIds: KnowledgeProjects(MeetingPermission.ReadApproved),
            MeetingProjectIds: options.Value.EnableMeetingContract && grants.Contains(MeetingPermission.ReadApproved)
                ? meetingScope : Array.Empty<string>(),
            GitHubProjectIds: canReadAnyGitHub ? resourceScope.SynTraceProjectIds : Array.Empty<string>(),
            GitHubBindingIds: githubBindings,
            GitHubUserId: canReadAnyGitHub ? identity.GitHubUserId : null,
            GitHubLogin: canReadAnyGitHub ? identity.GitHubLogin : null);
        // Admission must use the independently authorized source scopes, not
        // legacy fields that required all knowledge/GitHub grants simultaneously.
        var canAsk = sourceScopes.JiraProjectKeys.Count > 0 ||
            sourceScopes.DocumentationProjectIds.Count > 0 ||
            sourceScopes.RequirementsProjectIds.Count > 0 ||
            sourceScopes.MeetingKnowledgeProjectIds.Count > 0 ||
            sourceScopes.MeetingProjectIds.Count > 0 ||
            (sourceScopes.GitHubProjectIds.Count > 0 && sourceScopes.GitHubBindingIds.Count > 0);
        if (!canAsk) return new AssistantAccessContext(new([], []), null, false);

        // Resolve cross-source relationships from the actual project mapping, never
        // from commit messages, PR references or personal provider identity.
        // The binding IDs above have already passed the active installation,
        // non-suspended connection and non-revoked binding checks in this transaction.
        if (canReadJira && snapshot.Allows(PermissionKeys.GitHub.ReadActivity) &&
            sourceScopes.GitHubBindingIds.Count > 0 && sourceScopes.JiraProjectKeys.Count > 0)
        {
            var allowedBindingIds = sourceScopes.GitHubBindingIds.ToArray();
            var allowedProjectIds = sourceScopes.GitHubProjectIds.ToArray();
            var allowedJiraKeys = sourceScopes.JiraProjectKeys.ToArray();

            var candidates = await (
                from binding in db.Set<GitHubRepositoryBinding>().AsNoTracking()
                join project in db.Projects.IgnoreQueryFilters().AsNoTracking()
                    on binding.ProjectId equals project.ProjectId
                join jira in db.JiraProjects.IgnoreQueryFilters().AsNoTracking()
                    on project.JiraProjectId equals jira.Id
                where binding.CompanyId == companyId &&
                    project.CompanyId == companyId && jira.CompanyId == companyId &&
                    binding.IsActive && allowedBindingIds.Contains(binding.Id) &&
                    allowedProjectIds.Contains(project.ProjectId) &&
                    jira.Key != null && allowedJiraKeys.Contains(jira.Key)
                select new AssistantGitHubJiraProjectBinding(
                    binding.Id, project.ProjectId, jira.Key!)).ToArrayAsync(ct);

            // Exact scope membership avoids case-insensitive SQL collation widening
            // the authorized set. Stable ordering also keeps the history fence deterministic.
            sourceScopes = sourceScopes with
            {
                GitHubJiraProjectBindings = candidates.Where(mapping =>
                        !string.IsNullOrWhiteSpace(mapping.JiraProjectKey) &&
                        allowedBindingIds.Contains(mapping.BindingId, StringComparer.Ordinal) &&
                        allowedProjectIds.Contains(mapping.SynTraceProjectId, StringComparer.Ordinal) &&
                        allowedJiraKeys.Contains(mapping.JiraProjectKey, StringComparer.Ordinal))
                    .Distinct()
                    .OrderBy(mapping => mapping.BindingId, StringComparer.Ordinal)
                    .ThenBy(mapping => mapping.SynTraceProjectId, StringComparer.Ordinal)
                    .ThenBy(mapping => mapping.JiraProjectKey, StringComparer.Ordinal)
                    .ToArray()
            };
        }

        scope = scope with
        {
            FeatureAuthorization = new AssistantFeatureAuthorization(
                1, permissionState.Revision, permissionState.Permissions, sourceScopes)
        };

        // Publication changes include withdrawal and replacement of approved knowledge.
        // Conservatively invalidate history on any publication change in this company.
        var publicationRevision = await db.Set<KnowledgePublicationChange>().IgnoreQueryFilters()
            .Where(change => change.CompanyId == companyId)
            .MaxAsync(change => (long?)change.Id, ct) ?? 0L;

        var lifecycleRevision = await db.Companies.IgnoreQueryFilters().AsNoTracking()
            .Where(c => c.CompanyId == companyId).Select(c => c.LifecycleRevision).SingleAsync(ct);
        // Only grant a traceability watermark to actors with the feature's base
        // permissions. No remote AI call is made while the SQL locks are held.
        long? traceabilityRevision = null;
        if (snapshot.Allows(PermissionKeys.KnowledgeGraph.Read) &&
            sourceScopes.RequirementsProjectIds.Count > 0)
            traceabilityRevision = await db.Set<TraceabilityChange>().AsNoTracking()
                .Where(change => change.CompanyId == companyId)
                .MaxAsync(change => (long?)change.Id, ct) ?? 0L;

        return new AssistantAccessContext(scope, jiraAccountId, true)
        {
            TraceabilityRevision = traceabilityRevision,
            OrganizationLifecycleRevision = lifecycleRevision,
            KnowledgePublicationRevision = publicationRevision,
            HistoryCount = options.Value.EnableMeetingContract
                ? Math.Clamp(options.Value.MeetingHistoryCount, 1, 30) : 3
        };
    }
}
