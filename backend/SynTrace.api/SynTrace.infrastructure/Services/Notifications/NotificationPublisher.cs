using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Domain.Entities.Notifications;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Notifications;

// Called within the source event transaction. Persist only fixed descriptions
// and safe resource identifiers; never copy raw provider payloads or secrets.
public sealed class NotificationPublisher(SynTraceDbContext db, EmployeePermissionReader permissions)
{
    public async Task JiraAsync(string company, string connection, string? projectExternalId,
        string eventId, string eventType, string? issueKey, DateTime occurred, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(projectExternalId) || projectExternalId.Length > 128 ||
            occurred < DateTime.UtcNow.AddDays(-1)) return;
        if (!await db.JiraConnections.AsNoTracking().AnyAsync(c => c.CompanyId == company &&
            c.Id == connection && c.status && c.JiraConnectionType == JiraConnectionType.Company, ct)) return;
        var projects = await (from p in db.Projects.IgnoreQueryFilters().AsNoTracking()
            join j in db.JiraProjects.IgnoreQueryFilters().AsNoTracking() on p.JiraProjectId equals j.Id
            where p.CompanyId == company && j.CompanyId == company && j.ExternalId == projectExternalId
            select p.ProjectId).ToArrayAsync(ct);
        foreach (var project in projects)
            await ProjectAsync(company, project, "jira", eventId, eventType,
                "Jira issue activity", "A Jira issue changed in an authorized project.",
                issueKey, connection, projectExternalId, null, ct);
    }

    public async Task GitHubAsync(GitHubWebhookDelivery delivery, CancellationToken ct)
    {
        if (delivery.BindingId is null || delivery.ReceivedAtUtc < DateTime.UtcNow.AddDays(-1) ||
            delivery.EventName is not ("push" or "pull_request" or "repository")) return;
        var binding = await (from b in db.Set<GitHubRepositoryBinding>().AsNoTracking()
            join c in db.Set<GitHubConnection>().AsNoTracking() on b.CompanyId equals c.CompanyId
            join s in db.Set<GitHubRepositorySync>().AsNoTracking() on b.Id equals s.BindingId
            where b.CompanyId == delivery.CompanyId && b.Id == delivery.BindingId &&
                b.InstallationId == delivery.InstallationId && b.RepositoryId == delivery.RepositoryId &&
                b.IsActive && c.IsActive && !c.IsSuspended && c.InstallationId == b.InstallationId && !s.Revoked
            select b).SingleOrDefaultAsync(ct);
        if (binding is null) return;
        var type = delivery.EventName + (delivery.Action is null ? "" : "." + delivery.Action);
        await ProjectAsync(delivery.CompanyId, binding.ProjectId, "github", delivery.Id.ToString("N"),
            type, "GitHub repository activity", "GitHub reported activity in an authorized repository.",
            binding.Id, null, null, binding.Id, ct);
    }

    private async Task ProjectAsync(string company, string project, string source, string eventId,
        string type, string title, string description, string? resource, string? connection,
        string? jiraProject, string? binding, CancellationToken ct)
    {
        if (db.Database.CurrentTransaction is null) throw new InvalidOperationException("Notification requires source transaction.");
        // Prefer assigned project members. Also notify employees with explicitly
        // delegated all-project access; no role-name or account-ID assumptions.
        // Exclude opted-out recipients in SQL before resolving per-recipient
        // grants. Preserve default-enabled behavior for absent preferences.
        var preferences = db.Set<NotificationPreference>().AsNoTracking();
        var disabled = preferences.Where(p => p.CompanyId == company &&
            (source == "jira" ? !p.JiraEnabled : !p.GitHubEnabled));
        var actors = await db.Employees.IgnoreQueryFilters().AsNoTracking()
            .Where(e => e.CompanyId == company && !disabled.Any(p => p.EmployeeId == e.Id))
            .Select(e => e.Id).ToArrayAsync(ct);
        var members = (await db.EmployeeProjects.IgnoreQueryFilters().AsNoTracking()
            .Where(m => m.CompanyId == company && m.ProjectId == project)
            .Select(m => m.EmployeeId).ToArrayAsync(ct)).ToHashSet(StringComparer.Ordinal);
        foreach (var actor in actors)
        {
            var snapshot = await permissions.LoadAsync(company, actor, ct);
            if (snapshot is null || !snapshot.Allows(PermissionKeys.Notifications.Read) ||
                !snapshot.Allows(PermissionKeys.Projects.Read) ||
                (!members.Contains(actor) && !snapshot.Allows(PermissionKeys.Projects.AccessAll)) ||
                !snapshot.Allows(source == "jira" ? PermissionKeys.Jira.Read : PermissionKeys.GitHub.ReadActivity))
                continue;
            await StageAsync(company, actor, source, eventId, type, title, description,
                project, resource, connection, jiraProject, binding, ct);
        }
    }

    public async Task MembershipAsync(string company, string actor, string project, bool removed, CancellationToken ct)
    {
        var grants = await permissions.LoadAsync(company, actor, ct);
        if (grants is null || !grants.Allows(PermissionKeys.Notifications.Read)) return;
        var pref = await db.Set<NotificationPreference>().AsNoTracking().SingleOrDefaultAsync(
            p => p.CompanyId == company && p.EmployeeId == actor, ct);
        if (pref?.InternalEnabled == false) return;
        // Removal is a generic personal notice with no revoked project identifier.
        if (!removed && !grants.Allows(PermissionKeys.Projects.Read)) return;
        await StageAsync(company, actor, "internal", Guid.NewGuid().ToString("N"),
            removed ? "membership.removed" : "membership.changed", "Project membership changed",
            removed ? "Your project membership was removed." : "Your project membership was updated.",
            removed ? null : project, null, null, null, null, ct);
    }

    // Personal notices carry no role name, grant list, answer text or project data.
    // The source transaction owns the event revision and saves notification + push jobs.
    public Task EmployeeRolesChangedAsync(string company, string employee, string revision, CancellationToken ct) =>
        PersonalAsync(company, employee, revision, "authorization.roles.changed",
            "Your assigned roles changed", "Sign in again to refresh your workspace access.", false, ct);

    public async Task RolePermissionsChangedAsync(string company, string roleId, string revision, CancellationToken ct)
    {
        var employees = await (from assignment in db.UserRoles.AsNoTracking()
            join role in db.Roles.IgnoreQueryFilters().AsNoTracking() on assignment.RoleId equals role.Id
            join employee in db.Employees.IgnoreQueryFilters().AsNoTracking() on assignment.UserId equals employee.Id
            where role.Id == roleId && role.CompanyId == company && employee.CompanyId == company
            select employee.Id).Distinct().ToArrayAsync(ct);
        foreach (var actor in employees)
            await PersonalAsync(company, actor, revision, "authorization.permissions.changed",
                "Your permissions changed", "Refresh your workspace access to see the latest permissions.", false, ct);
    }

    public Task AssistantCompletedAsync(string company, string employee, string correlation, CancellationToken ct) =>
        PersonalAsync(company, employee, correlation, "assistant.completed", "Assistant answer ready",
            "Open your assistant history to check your answer.", true, ct);

    private async Task PersonalAsync(string company, string actor, string eventId,
        string type, string title, string description, bool requireAssistantHistory, CancellationToken ct)
    {
        if (db.Database.CurrentTransaction is null)
            throw new InvalidOperationException("Notification requires source transaction.");
        var grants = await permissions.LoadAsync(company, actor, ct);
        if (grants is null || !grants.Allows(PermissionKeys.Notifications.Read) ||
            (requireAssistantHistory && !grants.Allows(PermissionKeys.Assistant.ReadHistory))) return;
        var pref = await db.Set<NotificationPreference>().AsNoTracking()
            .SingleOrDefaultAsync(p => p.CompanyId == company && p.EmployeeId == actor, ct);
        if (pref?.InternalEnabled == false) return;
        await StageAsync(company, actor, "internal", eventId, type, title, description,
            null, null, null, null, null, ct);
    }

    private async Task StageAsync(string company, string actor, string source, string eventId,
        string type, string title, string description, string? project, string? resource,
        string? connection, string? jiraProject, string? binding, CancellationToken ct)
    {
        var id = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(
            new[] { company, actor, source, eventId, type, project, connection, binding })));
        var rows = db.Set<EmployeeNotification>();
        if (rows.Local.Any(n => n.Id == id) || await rows.AnyAsync(n => n.Id == id, ct)) return;
        rows.Add(new EmployeeNotification
        {
            Id = id, CompanyId = company, EmployeeId = actor, Source = source, EventType = type,
            Title = title, Description = description, ProjectId = project,
            ResourceId = resource is { Length: <= 450 } && !resource.Any(char.IsControl) ? resource : null,
            JiraConnectionId = connection, JiraProjectExternalId = jiraProject,
            GitHubBindingId = binding, CreatedAtUtc = DateTime.UtcNow
        });
        // Delivery jobs are staged in the same transaction as the notification.
        // A registration generation prevents stale jobs crossing device owners.
        var now = DateTime.UtcNow;
        var devices = await db.Set<PushDevice>().AsNoTracking().Where(d =>
            d.CompanyId == company && d.EmployeeId == actor && d.Enabled &&
            db.RefreshTokens.Any(t => t.Id == d.RefreshTokenId && t.EmployeeId == actor &&
                t.RevokedOn == null && t.ExpiredDate > now))
            .Select(d => new { d.TokenHash, d.RegistrationId }).ToArrayAsync(ct);
        foreach (var device in devices)
            db.Set<PushDelivery>().Add(new PushDelivery
            {
                Id = PushDeviceService.Hash(id + ":" + device.TokenHash + ":" + device.RegistrationId),
                NotificationId = id, TokenHash = device.TokenHash, RegistrationId = device.RegistrationId,
                CreatedAtUtc = now, NextAttemptAtUtc = now
            });
    }
}
