using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Notifications;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Notifications;

public sealed class NotificationService(SynTraceDbContext db, ICurrentTenant tenant,
    ICurrentEmployee employee, EmployeePermissionReader permissions)
{
    private IQueryable<EmployeeNotification> Rows => db.Set<EmployeeNotification>();
    private DbSet<NotificationPreference> Preferences => db.Set<NotificationPreference>();

    // The trusted background notifier also uses this query. Every identity is
    // explicit and current grants, preference, project and connection checks are shared.
    internal async Task<IQueryable<EmployeeNotification>?> VisibleAsync(string company, string actor, CancellationToken ct)
    {
        var grants = await permissions.LoadAsync(company, actor, ct);
        if (grants is null || !grants.Allows(PermissionKeys.Notifications.Read)) return null;
        var pref = await Preferences.AsNoTracking().SingleOrDefaultAsync(p => p.CompanyId == company && p.EmployeeId == actor, ct);
        var canProject = grants.Allows(PermissionKeys.Projects.Read);
        var all = grants.Allows(PermissionKeys.Projects.AccessAll);
        var jira = canProject && grants.Allows(PermissionKeys.Jira.Read) && (pref?.JiraEnabled ?? true);
        var github = canProject && grants.Allows(PermissionKeys.GitHub.ReadActivity) && (pref?.GitHubEnabled ?? true);
        var inside = pref?.InternalEnabled ?? true;
        var assistantHistory = grants.Allows(PermissionKeys.Assistant.ReadHistory);
        var projects = db.Projects.IgnoreQueryFilters().Where(p => p.CompanyId == company &&
            (all || p.EmployeeProjects.Any(m => m.CompanyId == company && m.EmployeeId == actor)));
        var jiraProjects = db.JiraProjects.IgnoreQueryFilters().Where(j => j.CompanyId == company);
        var bindings = from b in db.Set<GitHubRepositoryBinding>()
            join c in db.Set<GitHubConnection>() on b.CompanyId equals c.CompanyId
            join s in db.Set<GitHubRepositorySync>() on b.Id equals s.BindingId
            where b.CompanyId == company && b.IsActive && c.IsActive && !c.IsSuspended &&
                b.InstallationId == c.InstallationId && !s.Revoked
            select b;
        return Rows.Where(n => n.CompanyId == company && n.EmployeeId == actor &&
            ((inside && n.Source == "internal" &&
                (n.EventType != "assistant.completed" || assistantHistory) &&
                (n.ProjectId == null || (canProject && projects.Any(p => p.ProjectId == n.ProjectId)))) ||
             (jira && n.Source == "jira" && db.JiraConnections.Any(c => c.CompanyId == company &&
                c.Id == n.JiraConnectionId && c.status && c.JiraConnectionType == JiraConnectionType.Company) &&
                projects.Any(p => p.ProjectId == n.ProjectId && jiraProjects.Any(j =>
                    j.Id == p.JiraProjectId && j.ExternalId == n.JiraProjectExternalId))) ||
             (github && n.Source == "github" && projects.Any(p => p.ProjectId == n.ProjectId) &&
                bindings.Any(b => b.Id == n.GitHubBindingId && b.ProjectId == n.ProjectId))));
    }

    private async Task<IQueryable<EmployeeNotification>> RequireVisibleAsync(CancellationToken ct) =>
        await VisibleAsync(tenant.CompanyId, employee.EmployeeId, ct)
            ?? throw new RequestFailureException(403, "Notification access is restricted.");

    public async Task<NotificationPageDTO> ListAsync(NotificationQuery filter, CancellationToken ct)
    {
        if (filter.Offset < 0 || filter.Offset > int.MaxValue - 100 || filter.Limit is < 1 or > 100 ||
            filter.Source is not (null or "jira" or "github" or "internal"))
            throw new RequestFailureException(400, "Invalid notification filter.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var visible = await RequireVisibleAsync(ct);
        var query = visible.AsNoTracking();
        var filtered = filter.Source is not null || filter.ProjectId is not null || filter.IsRead.HasValue;
        if (filter.Source is not null) query = query.Where(n => n.Source == filter.Source);
        if (filter.ProjectId is not null) query = query.Where(n => n.ProjectId == filter.ProjectId);
        if (filter.IsRead is bool read) query = query.Where(n => (n.ReadAtUtc != null) == read);
        var totals = await visible.GroupBy(n => 1).Select(g => new
        {
            Total = g.Count(),
            Unread = g.Count(n => n.ReadAtUtc == null)
        }).SingleOrDefaultAsync(ct);
        var unread = totals?.Unread ?? 0;
        var total = filtered ? await query.CountAsync(ct) : totals?.Total ?? 0;
        var items = await query.OrderByDescending(n => n.CreatedAtUtc).ThenBy(n => n.Id)
            .Skip(filter.Offset).Take(filter.Limit).Select(n => new NotificationDTO(n.Id,
                n.Source, n.EventType, n.Title, n.Description, n.ProjectId, n.ResourceId,
                n.CreatedAtUtc, n.ReadAtUtc, n.ReadAtUtc != null)).ToListAsync(ct);
        await tx.CommitAsync(ct);
        var next = filter.Offset + items.Count;
        return new(items, filter.Offset, filter.Limit, total, next < total && items.Count > 0 ? next : null, unread);
    }

    public async Task<int> UnreadAsync(CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var visible = await RequireVisibleAsync(ct);
        var count = await visible.CountAsync(n => n.ReadAtUtc == null, ct);
        await tx.CommitAsync(ct);
        return count;
    }

    public async Task SetReadAsync(string id, bool read, CancellationToken ct)
    {
        if (id.Length != 64 || !id.All(Uri.IsHexDigit))
            throw new RequestFailureException(400, "Invalid notification ID.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var visible = await RequireVisibleAsync(ct);
        var row = visible.Where(n => n.Id == id);
        if (!await row.AnyAsync(ct)) throw new RequestFailureException(404, "Notification not found.");
        DateTime? stamp = read ? DateTime.UtcNow : null;
        await row.Where(n => (n.ReadAtUtc != null) != read)
            .ExecuteUpdateAsync(s => s.SetProperty(n => n.ReadAtUtc, stamp), ct);
        await tx.CommitAsync(ct);
    }

    public async Task<int> MarkAllReadAsync(CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var visible = await RequireVisibleAsync(ct);
        var now = DateTime.UtcNow;
        var count = await visible.Where(n => n.ReadAtUtc == null)
            .ExecuteUpdateAsync(s => s.SetProperty(n => n.ReadAtUtc, (DateTime?)now), ct);
        await tx.CommitAsync(ct);
        return count;
    }

    public async Task<NotificationPreferencesDTO> GetPreferencesAsync(CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        _ = await RequireVisibleAsync(ct);
        var p = await Preferences.AsNoTracking().SingleOrDefaultAsync(p =>
            p.CompanyId == tenant.CompanyId && p.EmployeeId == employee.EmployeeId, ct);
        await tx.CommitAsync(ct);
        return new(p?.JiraEnabled ?? true, p?.GitHubEnabled ?? true, p?.InternalEnabled ?? true);
    }

    public async Task<NotificationPreferencesDTO> SavePreferencesAsync(SetNotificationPreferencesRequest request, CancellationToken ct)
    {
        if (request.JiraEnabled is not bool jira || request.GitHubEnabled is not bool github ||
            request.InternalEnabled is not bool inside)
            throw new RequestFailureException(400, "All preference values are required.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        _ = await RequireVisibleAsync(ct);
        var p = await Preferences.SingleOrDefaultAsync(p =>
            p.CompanyId == tenant.CompanyId && p.EmployeeId == employee.EmployeeId, ct);
        if (p is null)
        {
            p = new NotificationPreference { CompanyId = tenant.CompanyId, EmployeeId = employee.EmployeeId };
            Preferences.Add(p);
        }
        p.JiraEnabled = jira; p.GitHubEnabled = github; p.InternalEnabled = inside;
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return new(jira, github, inside);
    }

    // No notification data is placed on SignalR. This signature is internal
    // and derived only from currently visible notifications.
    public async Task<string?> ReadHintAsync(string company, string actor, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var visible = await VisibleAsync(company, actor, ct);
        if (visible is null) return null;
        var latest = await visible.OrderByDescending(n => n.CreatedAtUtc).ThenBy(n => n.Id)
            .Select(n => n.Id).FirstOrDefaultAsync(ct);
        var counts = await visible.GroupBy(n => 1).Select(g => new
        {
            Total = g.Count(),
            Unread = g.Count(n => n.ReadAtUtc == null)
        }).SingleOrDefaultAsync(ct);
        await tx.CommitAsync(ct);
        return $"{latest}:{counts?.Total ?? 0}:{counts?.Unread ?? 0}";
    }
}
