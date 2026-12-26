using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Repositories;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services;

public sealed class DashboardStatisticsService(SynTraceDbContext db, ICurrentTenant tenant,
    ICurrentEmployee employee, EmployeePermissionReader permissions,
    IEmployeeIdentityLookupRepository identities)
{
    private const string ExactCollation = "Latin1_General_100_BIN2";

    private static DashboardMetric<T> Denied<T>() where T : class => new("forbidden", null);
    private static DashboardMetric<T> Unavailable<T>(string reason) where T : class =>
        new("unavailable", null, reason);
    private static DashboardMetric<T> Available<T>(T data, string? partialReason = null) where T : class =>
        partialReason is null ? new("available", data) : new("partial", data, partialReason);

    public async Task<DashboardStatisticsDTO> GetAsync(DashboardStatisticsQuery filter, CancellationToken ct)
    {
        if (filter.From is { } from && filter.To is { } to && from > to)
            throw new RequestFailureException(400, "from must not be after to.");
        if (filter.To == DateOnly.MaxValue)
            throw new RequestFailureException(400, "to is outside the supported date range.");

        var projectId = string.IsNullOrWhiteSpace(filter.ProjectId) ? null : filter.ProjectId.Trim();
        var now = DateTime.UtcNow;
        var today = DateOnly.FromDateTime(now);
        var company = tenant.CompanyId;
        var actor = employee.EmployeeId;

        // Use one consistent SQL snapshot including the current grants and bindings.
        // No HTTP calls, provider tokens, or external identities supplied by clients.
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var authority = await permissions.LoadAsync(company, actor, ct);
        if (authority is null || !authority.Allows(PermissionKeys.Dashboard.Read))
            throw new RequestFailureException(403, "Dashboard access is restricted.");
        bool Has(string key) => authority.Allows(key);
        var canReadProjects = Has(PermissionKeys.Projects.Read);
        var allProjects = Has(PermissionKeys.Projects.AccessAll);
        var projects = db.Projects.IgnoreQueryFilters().AsNoTracking().Where(p =>
            p.CompanyId == company && (allProjects || p.EmployeeProjects.Any(m =>
                m.CompanyId == company && m.EmployeeId == actor)));
        if (projectId is not null)
        {
            if (!canReadProjects || !await projects.AnyAsync(p => p.ProjectId == projectId, ct))
                throw new RequestFailureException(404, "Project not found.");
            projects = projects.Where(p => p.ProjectId == projectId);
        }

        var projectMetric = Denied<DashboardProjectCounts>();
        if (canReadProjects)
        {
            var counts = await projects.GroupBy(p => p.ProjectStatus)
                .Select(g => new { Status = g.Key, Count = g.Count() }).ToListAsync(ct);
            int Count(ProjectStatus s) => counts.Where(x => x.Status == s).Sum(x => x.Count);
            projectMetric = Available(new DashboardProjectCounts(counts.Sum(x => x.Count),
                Count(ProjectStatus.InProgress), Count(ProjectStatus.Completed), Count(ProjectStatus.NotStarted),
                Count(ProjectStatus.OnHold), Count(ProjectStatus.Cancelled), Count(ProjectStatus.Archived)));
        }

        var employeeMetric = Denied<DashboardPeopleCounts>();
        if (Has(PermissionKeys.Employees.Read))
        {
            var people = db.Employees.IgnoreQueryFilters().AsNoTracking().Where(e => e.CompanyId == company);
            if (projectId is not null)
                people = people.Where(e => db.EmployeeProjects.Any(m => m.CompanyId == company &&
                    m.EmployeeId == e.Id && m.ProjectId == projectId));
            employeeMetric = Available(new DashboardPeopleCounts(await people.CountAsync(ct)));
        }

        var clientMetric = Denied<DashboardClientCounts>();
        if (Has(PermissionKeys.Clients.Read))
        {
            var clients = db.Clients.IgnoreQueryFilters().AsNoTracking().Where(c => c.CompanyId == company);
            if (projectId is not null)
                clients = clients.Where(c => projects.Any(p => p.ClientId == c.ClientId));
            var counts = await clients.GroupBy(c => c.Status)
                .Select(g => new { Status = g.Key, Count = g.Count() }).ToListAsync(ct);
            int Count(ClientStatus s) => counts.Where(x => x.Status == s).Sum(x => x.Count);
            clientMetric = Available(new DashboardClientCounts(counts.Sum(x => x.Count),
                Count(ClientStatus.Active), Count(ClientStatus.Archived), Count(ClientStatus.Blocked)));
        }

        var tasks = Denied<DashboardIssueCounts>();
        var mine = Denied<DashboardIssueCounts>();
        var sprints = Denied<DashboardSprintCounts>();
        var canReadJira = canReadProjects && Has(PermissionKeys.Jira.Read);
        var canReadTasks = canReadJira && Has(PermissionKeys.Tasks.Read);
        var canReadOwn = canReadJira && Has(PermissionKeys.Tasks.ReadOwn);
        if (canReadTasks || canReadOwn)
        {
            var connection = await db.JiraConnections.AsNoTracking().Where(c => c.CompanyId == company &&
                    c.status && c.JiraConnectionType == JiraConnectionType.Company)
                .Select(c => new { c.CloudId, c.SyncStatus, c.LastSyncedAt }).SingleOrDefaultAsync(ct);
            var jiraProjects = db.JiraProjects.IgnoreQueryFilters().AsNoTracking().Where(j => j.CompanyId == company);
            if (!allProjects || projectId is not null)
                jiraProjects = jiraProjects.Where(j => projects.Any(p => p.JiraProjectId == j.Id));
            string? unavailable = connection is null ? "jiraDisconnected"
                : connection.LastSyncedAt is null ? "jiraNotSynchronized"
                : !await jiraProjects.AnyAsync(ct) ? "noAuthorizedJiraProjects" : null;

            if (unavailable is not null)
            {
                if (canReadTasks)
                {
                    tasks = Unavailable<DashboardIssueCounts>(unavailable);
                    sprints = Unavailable<DashboardSprintCounts>(unavailable);
                }
                if (canReadOwn) mine = Unavailable<DashboardIssueCounts>(unavailable);
            }
            else
            {
                var issues = db.JiraIssues.IgnoreQueryFilters().AsNoTracking().Where(i =>
                    i.CompanyId == company && i.ProjectExternalId != null &&
                    jiraProjects.Any(j => j.ExternalId == i.ProjectExternalId));
                var dated = issues;
                if (filter.From is { } dateFrom)
                {
                    var start = dateFrom.ToDateTime(TimeOnly.MinValue, DateTimeKind.Utc);
                    dated = dated.Where(i => i.SourceUpdatedAt >= start);
                }
                if (filter.To is { } dateTo)
                {
                    var end = dateTo.AddDays(1).ToDateTime(TimeOnly.MinValue, DateTimeKind.Utc);
                    dated = dated.Where(i => i.SourceUpdatedAt < end);
                }
                var syncStatus = connection!.SyncStatus.ToString();
                var lastSynced = connection.LastSyncedAt;
                var partial = syncStatus == "Completed" ? null : "jiraSyncNotCompleted";

                if (canReadTasks)
                {
                    var counts = await CountIssuesAsync(dated, today, syncStatus, lastSynced, ct);
                    tasks = Available(counts, partial ??
                        (counts.UnknownIssueType > 0 || counts.UnknownOverdueStatus > 0 ? "issueMetadataIncomplete" : null));

                    // Only sprints referenced by authorized issues are visible. Do not
                    // expose unrelated company boards/sprints via aggregated counts.
                    var visibleSprints = db.JiraSprints.IgnoreQueryFilters().AsNoTracking()
                        .Where(s => s.CompanyId == company && issues.Any(i => i.SprintIdsJson != null &&
                            i.SprintIdsJson.Contains("\"" + s.ExternalId + "\"")));
                    var sprintGroups = await visibleSprints.GroupBy(s => s.State)
                        .Select(g => new DashboardGroupCount(g.Key, g.Count())).ToListAsync(ct);
                    int SprintCount(string state) => sprintGroups.Where(g =>
                        string.Equals(g.Key, state, StringComparison.OrdinalIgnoreCase)).Sum(g => g.Count);
                    var unknown = await issues.CountAsync(i => i.SprintIdsJson == null, ct);
                    var total = sprintGroups.Sum(g => g.Count);
                    var active = SprintCount("active");
                    var future = SprintCount("future");
                    var closed = SprintCount("closed");
                    sprints = Available(new DashboardSprintCounts(total, active, future, closed,
                        total - active - future - closed, unknown, syncStatus, lastSynced),
                        partial ?? (unknown > 0 ? "sprintMetadataIncomplete" : null));
                }

                if (canReadOwn)
                {
                    var identity = await identities.GetEmployeeIdentityAsync(company, actor, ct);
                    if (identity is null || identity.JiraIdentityAmbiguous ||
                        string.IsNullOrWhiteSpace(identity.JiraAccountId) ||
                        !string.Equals(identity.JiraCloudId, connection.CloudId, StringComparison.Ordinal))
                        mine = Unavailable<DashboardIssueCounts>("personalJiraIdentityRequired");
                    else
                    {
                        var accountId = identity.JiraAccountId;
                        var personal = dated.Where(i => i.AssigneeAccountId != null &&
                            EF.Functions.Collate(i.AssigneeAccountId, ExactCollation) == accountId);
                        var counts = await CountIssuesAsync(personal, today, syncStatus, lastSynced, ct);
                        mine = Available(counts, partial ??
                            (counts.UnknownIssueType > 0 || counts.UnknownOverdueStatus > 0 ? "issueMetadataIncomplete" : null));
                    }
                }
            }
        }

        var github = Denied<DashboardGitHubCounts>();
        if (canReadProjects && Has(PermissionKeys.GitHub.ReadActivity))
            github = await CountGitHubAsync(company, projects, ct);

        await tx.CommitAsync(ct);
        return new(projectId, filter.From, filter.To, now, today, projectMetric, employeeMetric,
            clientMetric, tasks, mine, sprints, github);
    }

    private static async Task<DashboardIssueCounts> CountIssuesAsync(IQueryable<JiraIssue> issues,
        DateOnly today, string syncStatus, DateTime? lastSynced, CancellationToken ct)
    {
        // All counts run in SQL; category "done" is authoritative, not a guessed
        // status name. Unknown categories are reported, never counted as overdue.
        var statuses = await issues.GroupBy(i => i.Status)
            .Select(g => new DashboardGroupCount(g.Key, g.Count())).ToListAsync(ct);
        var priorities = await issues.GroupBy(i => i.Priority)
            .Select(g => new DashboardGroupCount(g.Key, g.Count())).ToListAsync(ct);
        var types = await issues.GroupBy(i => i.IssueType)
            .Select(g => new DashboardGroupCount(g.Key, g.Count())).ToListAsync(ct);
        // Compute overdue counters with category grouping in a single SQL aggregate.
        // Keep the same SQL category comparison semantics (including null values).
        var categoryRows = await issues.GroupBy(i => i.StatusCategory)
            .Select(g => new
            {
                Key = g.Key,
                Count = g.Count(),
                Overdue = g.Count(i => i.DueDate < today &&
                    (i.StatusCategory == "new" || i.StatusCategory == "indeterminate")),
                UnknownOverdue = g.Count(i => i.DueDate < today &&
                    (i.StatusCategory == null || (i.StatusCategory != "new" &&
                     i.StatusCategory != "indeterminate" && i.StatusCategory != "done")))
            }).ToListAsync(ct);
        var categories = categoryRows.Select(g => new DashboardGroupCount(g.Key, g.Count)).ToList();
        var overdue = categoryRows.Sum(g => g.Overdue);
        var unknownOverdue = categoryRows.Sum(g => g.UnknownOverdue);
        var bugs = types.Where(g => string.Equals(g.Key, "Bug", StringComparison.OrdinalIgnoreCase)).Sum(g => g.Count);
        static DashboardGroupCount[] Sort(List<DashboardGroupCount> groups) =>
            groups.OrderByDescending(g => g.Count).ThenBy(g => g.Key, StringComparer.Ordinal).ToArray();
        return new(statuses.Sum(g => g.Count), bugs, types.Where(g => g.Key == null).Sum(g => g.Count),
            overdue, unknownOverdue, Sort(statuses), Sort(priorities), Sort(types), Sort(categories),
            syncStatus, lastSynced);
    }

    private async Task<DashboardMetric<DashboardGitHubCounts>> CountGitHubAsync(
        string company, IQueryable<Project> projects, CancellationToken ct)
    {
        var connected = await db.Set<GitHubConnection>().AsNoTracking().AnyAsync(c =>
            c.CompanyId == company && c.IsActive && !c.IsSuspended, ct);
        if (!connected) return Unavailable<DashboardGitHubCounts>("githubDisconnectedOrSuspended");

        var bindings = from b in db.Set<GitHubRepositoryBinding>().AsNoTracking()
            join c in db.Set<GitHubConnection>().AsNoTracking() on b.CompanyId equals c.CompanyId
            where b.CompanyId == company && b.IsActive && c.IsActive && !c.IsSuspended &&
                b.InstallationId == c.InstallationId && projects.Any(p => p.ProjectId == b.ProjectId)
            select b;
        var eligible = from b in bindings
            join s in db.Set<GitHubRepositorySync>().AsNoTracking() on b.Id equals s.BindingId
            where !s.Revoked
            select new { b.Id, b.RepositoryId, s.LastSuccessAtUtc, s.LastFailure, s.CompletedVersion, s.RequestedVersion };
        // Revoked or missing sync bindings are outside the activity-read scope.
        var total = await eligible.Select(b => b.RepositoryId).Distinct().CountAsync(ct);
        if (total == 0) return Unavailable<DashboardGitHubCounts>("noAuthorizedGitHubRepositories");

        var ready = eligible.Where(s => s.LastSuccessAtUtc != null && s.CompletedVersion > 0);
        var readyCount = await ready.Select(s => s.RepositoryId).Distinct().CountAsync(ct);
        if (readyCount == 0) return Unavailable<DashboardGitHubCounts>("githubNotSynchronized");

        // Count distinct repository/kind/entity tuples so a repository mapped to two
        // authorized projects does not double-count its commits or pull requests.
        var items = (from i in db.Set<GitHubSyncedItem>().AsNoTracking()
            join s in ready on i.BindingId equals s.Id
            where i.Kind == "commit" || i.Kind == "pull_request"
            select new { s.RepositoryId, i.Kind, i.EntityId }).Distinct();
        // One grouped count over the distinct authorized repository/entity tuples.
        var activity = await items.GroupBy(i => 1).Select(g => new
        {
            Commits = g.Count(i => i.Kind == "commit"),
            PullRequests = g.Count(i => i.Kind == "pull_request")
        }).SingleOrDefaultAsync(ct);
        var commits = activity?.Commits ?? 0;
        var prs = activity?.PullRequests ?? 0;
        var oldest = await ready.MinAsync(s => s.LastSuccessAtUtc, ct);
        var incomplete = readyCount != total || await eligible.AnyAsync(s =>
            s.LastFailure != null || s.RequestedVersion > s.CompletedVersion, ct);
        return Available(new DashboardGitHubCounts(total, readyCount, commits, prs, oldest),
            incomplete ? "githubSyncIncomplete" : null);
    }
}
