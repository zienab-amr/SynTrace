using System.Data;
using System.Globalization;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Integrations.Jira;

/// <summary>Read-only SQL projection. All scopes and personal identity come from
/// current server-side authorization, never from a requested Jira identity.</summary>
public sealed class JiraTasksReadService(SynTraceDbContext db, ICurrentTenant tenant,
    ICurrentEmployee employee, EmployeePermissionReader permissions,
    IEmployeeIdentityLookupRepository identities)
{
    private const string ExactCollation = "Latin1_General_100_BIN2";
    private sealed record Scope(string CompanyId, string SiteUrl, string SyncStatus,
        DateTime? LastSyncedAt, IQueryable<Project> Projects, IQueryable<JiraIssue> Issues);

    private async Task<Scope> BuildScopeAsync(string? projectId, bool ownOnly,
        bool allowOwnFallback, CancellationToken ct)
    {
        var company = tenant.CompanyId;
        var actor = employee.EmployeeId;
        var authority = await permissions.LoadAsync(company, actor, ct);
        if (authority is null || !authority.Allows(PermissionKeys.Projects.Read) ||
            !authority.Allows(PermissionKeys.Jira.Read))
            throw new RequestFailureException(403, "Projects.Read and Jira.Read are required.");

        var readAll = authority.Allows(PermissionKeys.Tasks.Read);
        var readOwn = authority.Allows(PermissionKeys.Tasks.ReadOwn);
        if (ownOnly ? !readOwn : !readAll && !(allowOwnFallback && readOwn))
            throw new RequestFailureException(403, "The required task permission is missing.");

        var allProjects = authority.Allows(PermissionKeys.Projects.AccessAll);
        var projects = db.Projects.IgnoreQueryFilters().AsNoTracking()
            .Where(p => p.CompanyId == company &&
                (allProjects || p.EmployeeProjects.Any(m => m.CompanyId == company && m.EmployeeId == actor)));
        if (projectId is not null)
        {
            if (!await projects.AnyAsync(p => p.ProjectId == projectId, ct))
                throw new RequestFailureException(404, "Project not found.");
            projects = projects.Where(p => p.ProjectId == projectId);
        }

        var connection = await db.JiraConnections.AsNoTracking()
            .Where(c => c.CompanyId == company && c.status && c.JiraConnectionType == JiraConnectionType.Company)
            .Select(c => new { c.CloudId, c.SiteUrl, c.SyncStatus, c.LastSyncedAt }).SingleOrDefaultAsync(ct)
            ?? throw new RequestFailureException(409, "Connect the company Jira account first.");

        var jiraProjects = db.JiraProjects.IgnoreQueryFilters().AsNoTracking().Where(j => j.CompanyId == company);
        if (!allProjects || projectId is not null)
            jiraProjects = jiraProjects.Where(j => projects.Any(p => p.JiraProjectId == j.Id));
        if (projectId is not null && !await jiraProjects.AnyAsync(ct))
            throw new RequestFailureException(404, "No synchronized Jira project is mapped to this project.");

        var issues = db.JiraIssues.IgnoreQueryFilters().AsNoTracking()
            .Where(i => i.CompanyId == company && i.ProjectExternalId != null &&
                jiraProjects.Any(j => j.ExternalId == i.ProjectExternalId));

        if (ownOnly || !readAll)
        {
            var identity = await identities.GetEmployeeIdentityAsync(company, actor, ct);
            if (identity is null || identity.JiraIdentityAmbiguous || string.IsNullOrWhiteSpace(identity.JiraAccountId) ||
                !string.Equals(identity.JiraCloudId, connection.CloudId, StringComparison.Ordinal))
                throw new RequestFailureException(409, "A verified personal Jira account on the connected company site is required.");
            var accountId = identity.JiraAccountId;
            issues = issues.Where(i => i.AssigneeAccountId != null &&
                EF.Functions.Collate(i.AssigneeAccountId, ExactCollation) == accountId);
        }

        return new(company, connection.SiteUrl, connection.SyncStatus.ToString(),
            connection.LastSyncedAt, projects, issues);
    }

    public async Task<JiraTaskPageDTO> ListAsync(JiraTasksQuery filter, string? routeProjectId,
        bool ownOnly, bool bugsOnly, CancellationToken ct)
    {
        if (filter.Offset < 0 || filter.Offset > int.MaxValue - 100 || filter.Limit is < 1 or > 100)
            throw new RequestFailureException(400, "Use a non-negative offset and limit between 1 and 100.");
        if (filter.DueFrom is { } fromDate && filter.DueTo is { } toDate && fromDate > toDate)
            throw new RequestFailureException(400, "dueFrom must not be after dueTo.");

        var projectId = Normalize(filter.ProjectId);
        if (routeProjectId is not null && projectId is not null &&
            !string.Equals(routeProjectId, projectId, StringComparison.Ordinal))
            throw new RequestFailureException(400, "Conflicting project IDs.");
        projectId = routeProjectId ?? projectId;

        // Keep authorization, connection, membership, data and enrichment reads in
        // one consistent SQL transaction. No remote Jira requests inside it.
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var scope = await BuildScopeAsync(projectId, ownOnly, false, ct);
        var query = scope.Issues;

        if (bugsOnly)
            query = query.Where(i => i.IssueType != null && i.IssueType.ToLower() == "bug");

        if (Normalize(filter.Search) is { } search)
            query = query.Where(i => i.Key.Contains(search) ||
                (i.Summary != null && i.Summary.Contains(search)) ||
                (i.Description != null && i.Description.Contains(search)));
        if (Normalize(filter.Status) is { } status)
            query = query.Where(i => i.Status == status);
        if (Normalize(filter.IssueType) is { } issueType)
            query = query.Where(i => i.IssueType == issueType || i.IssueTypeId == issueType);
        if (Normalize(filter.Priority) is { } priority)
            query = query.Where(i => i.Priority == priority || i.PriorityId == priority);
        if (Normalize(filter.AssigneeAccountId) is { } assignee)
            query = query.Where(i => i.AssigneeAccountId != null &&
                EF.Functions.Collate(i.AssigneeAccountId, ExactCollation) == assignee);
        if (Normalize(filter.SprintId) is { } sprint)
        {
            if (!long.TryParse(sprint, NumberStyles.None, CultureInfo.InvariantCulture, out var sprintId) || sprintId <= 0)
                throw new RequestFailureException(400, "sprintId must be a positive Jira sprint ID.");
            // Stored IDs are canonical numeric strings in a JSON array. Quoting
            // prevents substring matches (e.g. sprint 1 must not match sprint 11).
            var token = JsonSerializer.Serialize(sprintId.ToString(CultureInfo.InvariantCulture));
            query = query.Where(i => i.SprintIdsJson != null && i.SprintIdsJson.Contains(token));
        }
        if (filter.DueFrom is { } dueFrom)
            query = query.Where(i => i.DueDate >= dueFrom);
        if (filter.DueTo is { } dueTo)
            query = query.Where(i => i.DueDate <= dueTo);

        var direction = filter.SortDirection?.Trim().ToLowerInvariant();
        var sort = filter.SortBy?.Trim().ToLowerInvariant();
        if (direction is not ("asc" or "desc"))
            throw new RequestFailureException(400, "sortDirection must be asc or desc.");
        var asc = direction == "asc";
        IOrderedQueryable<JiraIssue> ordered = sort switch
        {
            "updatedat" => asc ? query.OrderBy(i => i.SourceUpdatedAt ?? i.UpdatedAt)
                : query.OrderByDescending(i => i.SourceUpdatedAt ?? i.UpdatedAt),
            "duedate" => asc ? query.OrderBy(i => i.DueDate == null).ThenBy(i => i.DueDate)
                : query.OrderBy(i => i.DueDate == null).ThenByDescending(i => i.DueDate),
            "key" => asc ? query.OrderBy(i => i.Key) : query.OrderByDescending(i => i.Key),
            "summary" => asc ? query.OrderBy(i => i.Summary) : query.OrderByDescending(i => i.Summary),
            _ => throw new RequestFailureException(400, "sortBy must be updatedAt, dueDate, key or summary.")
        };

        var total = await query.CountAsync(ct);
        var rows = await ordered.ThenBy(i => i.Id).Skip(filter.Offset).Take(filter.Limit).ToListAsync(ct);
        var items = await EnrichAsync(scope, rows, ct);
        await tx.CommitAsync(ct);

        var next = (long)filter.Offset + items.Count;
        return new(items, filter.Offset, filter.Limit, total,
            next < total && items.Count > 0 ? (int)next : null,
            scope.SyncStatus, scope.LastSyncedAt);
    }

    public async Task<JiraTaskDTO> DetailAsync(string key, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(key) || key.Length > 64)
            throw new RequestFailureException(400, "A valid Jira issue key is required.");
        key = key.Trim();
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var scope = await BuildScopeAsync(null, false, true, ct);
        var rows = await scope.Issues.Where(i => i.Key == key).Take(2).ToListAsync(ct);
        if (rows.Count == 0)
            throw new RequestFailureException(404, "Issue not found.");
        if (rows.Count > 1)
            throw new RequestFailureException(409, "Issue key is ambiguous. Synchronize Jira and retry.");
        var items = await EnrichAsync(scope, rows, ct);
        await tx.CommitAsync(ct);
        return items[0];
    }

    private async Task<IReadOnlyList<JiraTaskDTO>> EnrichAsync(Scope scope,
        IReadOnlyList<JiraIssue> rows, CancellationToken ct)
    {
        if (rows.Count == 0) return [];
        var company = scope.CompanyId;
        var projectIds = rows.Select(i => i.ProjectExternalId).OfType<string>().Distinct().ToArray();
        var mappings = await (from p in scope.Projects
            join j in db.JiraProjects.IgnoreQueryFilters().AsNoTracking() on p.JiraProjectId equals j.Id
            where j.CompanyId == company && projectIds.Contains(j.ExternalId)
            select new { j.ExternalId, p.ProjectId, p.ProjectName }).ToListAsync(ct);
        var byProject = mappings.ToLookup(x => x.ExternalId, StringComparer.Ordinal);
        var accountIds = rows.Select(i => i.AssigneeAccountId).OfType<string>().Distinct().ToArray();
        var users = await db.JiraUsers.IgnoreQueryFilters().AsNoTracking()
            .Where(u => u.CompanyId == company && accountIds.Contains(u.AccountId))
            .Select(u => new { u.AccountId, u.DisplayName }).ToListAsync(ct);
        var byUser = users.ToLookup(u => u.AccountId, StringComparer.Ordinal);
        var sprintIdsByIssue = rows.ToDictionary(i => i.Id, i => ReadSprintIds(i.SprintIdsJson));
        var sprintIds = sprintIdsByIssue.Values.OfType<string[]>().SelectMany(x => x).Distinct().ToArray();
        var sprints = await db.JiraSprints.IgnoreQueryFilters().AsNoTracking()
            .Where(s => s.CompanyId == company && sprintIds.Contains(s.ExternalId))
            .Select(s => new JiraTaskSprintDTO(s.ExternalId, s.Name, s.State, s.StartDate, s.EndDate))
            .ToListAsync(ct);
        var bySprint = sprints.ToLookup(s => s.Id, StringComparer.Ordinal);

        return rows.Select(i =>
        {
            var ids = sprintIdsByIssue[i.Id];
            var assigned = i.AssigneeAccountId is { } id
                ? new JiraTaskAssigneeDTO(id, byUser[id].SingleOrDefault()?.DisplayName) : null;
            return new JiraTaskDTO(i.Id, i.ExternalId, i.Key, i.Summary, i.Description,
                i.Status, i.IssueTypeId, i.IssueType, i.PriorityId, i.Priority,
                i.ProjectExternalId, i.ProjectKey,
                byProject[i.ProjectExternalId ?? ""].OrderBy(p => p.ProjectId, StringComparer.Ordinal)
                    .Select(p => new JiraTaskProjectDTO(p.ProjectId, p.ProjectName)).ToArray(),
                assigned, i.DueDate, ids,
                ids?.Select(s => bySprint[s].SingleOrDefault() ?? new JiraTaskSprintDTO(s, null, null, null, null)).ToArray(),
                i.SourceUpdatedAt, i.UpdatedAt, BuildUrl(scope.SiteUrl, i.Key));
        }).ToArray();
    }

    private static string[]? ReadSprintIds(string? json)
    {
        if (json is null) return null;
        try
        {
            return JsonSerializer.Deserialize<string[]>(json)?
                .Where(s => !string.IsNullOrWhiteSpace(s)).Distinct(StringComparer.Ordinal).ToArray();
        }
        catch (JsonException) { return null; }
    }

    private static string? BuildUrl(string site, string key)
    {
        if (!Uri.TryCreate(site, UriKind.Absolute, out var uri) || uri.Scheme != Uri.UriSchemeHttps ||
            !string.IsNullOrEmpty(uri.UserInfo) || !string.IsNullOrEmpty(uri.Query) || !string.IsNullOrEmpty(uri.Fragment))
            return null;
        return site.TrimEnd('/') + "/browse/" + Uri.EscapeDataString(key);
    }

    private static string? Normalize(string? value) => string.IsNullOrWhiteSpace(value) ? null : value.Trim();
}
