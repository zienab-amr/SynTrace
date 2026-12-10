using System.Data;
using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Integrations.Jira;

// Authorization result is an internal, short-lived observation, not a bearer grant.
// Future preview/confirmation callers must re-resolve it and check exact targets.
public sealed record JiraAuthorizedWriteTarget(string Operation, string? IssueKey, string? IssueId);
public sealed record JiraWriteAuthority(string CompanyId, string EmployeeId, string ProjectId,
    string CompanyConnectionId, string PersonalConnectionId, string CloudId, string JiraAccountId,
    string JiraProjectId, string ProjectKey, string AuthorizationRevision,
    IReadOnlyList<JiraAuthorizedWriteTarget> Targets);

public sealed class JiraWriteAuthorizationService(SynTraceDbContext db, EmployeePermissionReader permissions,
    JiraApiClient jira)
{
    private static string? ProviderPermission(string operation) => operation switch
    {
        "create" => "CREATE_ISSUES", "edit" => "EDIT_ISSUES", "assign" => "ASSIGN_ISSUES",
        "comment" => "ADD_COMMENTS", "transition" => "TRANSITION_ISSUES", "delete" => "DELETE_ISSUES",
        _ => null
    };

    public async Task<JiraWriteAuthority> AuthorizeAsync(string companyId, string employeeId,
        JiraWriteAuthorizationRequest request, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(request.ProjectId) || request.ProjectId.Length > 450 ||
            request.ProjectId.Any(char.IsControl) || request.Actions is null ||
            request.Actions.Count is < 1 or > JiraWriteOperationPolicy.MaxActionsIncludingSubtasks)
            throw new RequestFailureException(400, "Invalid Jira write scope.");
        var requested = request.Actions.ToArray();
        if (requested.Any(a => a is null || ProviderPermission(a.Operation) is null ||
            (a.Operation == "create" ? a.IssueKey is not null :
                string.IsNullOrWhiteSpace(a.IssueKey) || a.IssueKey.Length > 64 ||
                a.IssueKey.Any(c => !(char.IsAsciiLetterOrDigit(c) || c == '-' || c == '_')))))
            throw new RequestFailureException(400, "Each Jira operation requires an exact supported target.");
        var initial = await ResolveAsync(companyId, employeeId, request.ProjectId, requested, ct);
        var verified = new List<JiraAuthorizedWriteTarget>();
        try
        {
            if (!await jira.HasPersonalWriteScopeAsync(initial.PersonalConnectionId, companyId, employeeId,
                initial.CloudId, initial.JiraAccountId, ct))
                throw new RequestFailureException(409, "Reconnect your personal Jira account with write consent.");

            using var myself = await jira.SendAsync(initial.PersonalConnectionId, HttpMethod.Get,
                "/rest/api/3/myself", cancellationToken: ct);
            if (myself is null || ReadText(myself.RootElement, "accountId") != initial.JiraAccountId)
                throw new RequestFailureException(403, "The personal Jira account could not be verified.");

            // Check the live project identity even for create-only plans.
            using var project = await jira.SendAsync(initial.PersonalConnectionId, HttpMethod.Get,
                "/rest/api/3/project/" + Uri.EscapeDataString(initial.JiraProjectId), cancellationToken: ct);
            if (project is null || ReadText(project.RootElement, "id") != initial.JiraProjectId ||
                ReadText(project.RootElement, "key") != initial.ProjectKey)
                throw new RequestFailureException(409, "The mapped Jira project changed. Refresh synchronization.");

            foreach (var group in requested.GroupBy(a => a.IssueKey, StringComparer.Ordinal))
            {
                string? issueId = null;
                if (group.Key is { } key)
                {
                    var local = initial.Targets.First(t => t.IssueKey == key);
                    using var issue = await jira.SendAsync(initial.PersonalConnectionId, HttpMethod.Get,
                        "/rest/api/3/issue/" + Uri.EscapeDataString(local.IssueId!) + "?fields=project", cancellationToken: ct);
                    if (issue is null || ReadText(issue.RootElement, "id") != local.IssueId ||
                        ReadText(issue.RootElement, "key") != key ||
                        !issue.RootElement.TryGetProperty("fields", out var fields) ||
                        !fields.TryGetProperty("project", out var mapped) ||
                        ReadText(mapped, "id") != initial.JiraProjectId)
                        throw new RequestFailureException(409, "A Jira issue changed or is outside the mapped project.");
                    issueId = local.IssueId;
                }
                var required = group.Select(a => ProviderPermission(a.Operation)!).Append("BROWSE_PROJECTS")
                    .Distinct(StringComparer.Ordinal).ToArray();
                var context = issueId is null ? "projectId=" + Uri.EscapeDataString(initial.JiraProjectId) :
                    "issueId=" + Uri.EscapeDataString(issueId);
                using var response = await jira.SendAsync(initial.PersonalConnectionId, HttpMethod.Get,
                    "/rest/api/3/mypermissions?" + context + "&permissions=" +
                    Uri.EscapeDataString(string.Join(",", required)), cancellationToken: ct);
                if (response is null || !response.RootElement.TryGetProperty("permissions", out var grants) ||
                    grants.ValueKind != JsonValueKind.Object ||
                    required.Any(key => !grants.TryGetProperty(key, out var permission) ||
                        permission.ValueKind != JsonValueKind.Object ||
                        !permission.TryGetProperty("havePermission", out var allowed) ||
                        allowed.ValueKind != JsonValueKind.True))
                    throw new RequestFailureException(403, "Your Jira account lacks a required project or issue permission.");
                verified.AddRange(group.Select(a => new JiraAuthorizedWriteTarget(a.Operation, a.IssueKey, issueId)));
            }
        }
        catch (HttpRequestException ex) when (ex.StatusCode is HttpStatusCode.Unauthorized)
        { throw new RequestFailureException(409, "Reconnect your personal Jira account."); }
        catch (HttpRequestException ex) when (ex.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.NotFound)
        { throw new RequestFailureException(403, "Your Jira account cannot access the selected target."); }
        catch (HttpRequestException)
        { throw new RequestFailureException(503, "Jira authorization is temporarily unavailable."); }
        catch (CryptographicException)
        { throw new RequestFailureException(409, "Reconnect your personal Jira account."); }
        catch (InvalidOperationException)
        { throw new RequestFailureException(409, "Jira connection or authorization changed."); }
        catch (JsonException)
        { throw new RequestFailureException(503, "Jira returned invalid authorization data."); }

        // No SQL locks across HTTP. Re-read every local grant, mapping, actor and
        // target after the provider checks; refuse a changed scope.
        var current = await ResolveAsync(companyId, employeeId, request.ProjectId, requested, ct);
        if ((initial with { Targets = current.Targets }) != current ||
            !initial.Targets.SequenceEqual(current.Targets))
            throw new RequestFailureException(409, "Jira authorization changed. Reload the preview.");
        return current;
    }

    private async Task<JiraWriteAuthority> ResolveAsync(string companyId, string employeeId,
        string projectId, JiraWriteTargetRequest[] requested, CancellationToken ct)
    {
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var result = await ResolveLocalAsync(companyId, employeeId, projectId, requested, ct);
        await tx.CommitAsync(ct);
        return result;
    }

    internal async Task<JiraWriteAuthority> ResolveLocalAsync(string companyId, string employeeId,
        string projectId, JiraWriteTargetRequest[] requested, CancellationToken ct, bool resolveTargets = true)
    {
        if (db.Database.CurrentTransaction is null)
            throw new InvalidOperationException("A transaction is required for the Jira authorization fence.");
        var actor = await permissions.LoadAsync(companyId, employeeId, ct);
        if (!JiraWriteOperationPolicy.CanProposePlan(actor, requested.Select(a => a.Operation).ToArray(), requested.Length))
            throw new RequestFailureException(403, "The required SynTrace Jira write permissions are missing.");
        var all = actor!.Allows(PermissionKeys.Projects.AccessAll);
        var project = await (from p in db.Projects.IgnoreQueryFilters().AsNoTracking()
            join j in db.JiraProjects.IgnoreQueryFilters().AsNoTracking() on p.JiraProjectId equals j.Id
            where p.CompanyId == companyId && p.ProjectId == projectId && j.CompanyId == companyId &&
                (all || p.EmployeeProjects.Any(m => m.CompanyId == companyId && m.EmployeeId == employeeId))
            select new { p.ProjectId, j.ExternalId, j.Key }).SingleOrDefaultAsync(ct);
        if (project is null || project.ProjectId != projectId || string.IsNullOrWhiteSpace(project.Key) ||
            string.IsNullOrWhiteSpace(project.ExternalId))
            throw new RequestFailureException(404, "Authorized mapped Jira project not found.");

        var company = await db.JiraConnections.AsNoTracking().SingleOrDefaultAsync(c =>
            c.CompanyId == companyId && c.status && c.JiraConnectionType == JiraConnectionType.Company, ct);
        if (company is null || company.CompanyId != companyId || company.LastSyncedAt is null ||
            string.IsNullOrWhiteSpace(company.CloudId))
            throw new RequestFailureException(409, "Connect and synchronize the company Jira site first.");
        var personal = await db.JiraConnections.AsNoTracking().SingleOrDefaultAsync(c =>
            c.CompanyId == companyId && c.ConnectedByEmployeeId == employeeId &&
            c.status && c.JiraConnectionType == JiraConnectionType.Employee, ct);
        if (personal is null || personal.CompanyId != companyId || personal.ConnectedByEmployeeId != employeeId ||
            personal.CloudId != company.CloudId || string.IsNullOrWhiteSpace(personal.JiraAccountId) ||
            string.IsNullOrWhiteSpace(personal.EncryptedAccessToken))
            throw new RequestFailureException(409, "Connect or reconnect your personal Jira account with write consent.");

        var targets = new List<JiraAuthorizedWriteTarget>();
        foreach (var a in requested)
        {
            if (a.Operation == "create") { targets.Add(new(a.Operation, null, null)); continue; }
            // Historical ledger access checks the original project, actor and
            // grants without requiring a previously deleted issue to exist.
            // This path never authorizes an external mutation.
            if (!resolveTargets) { targets.Add(new(a.Operation, a.IssueKey, null)); continue; }
            var issue = await db.JiraIssues.IgnoreQueryFilters().AsNoTracking().Where(i =>
                i.CompanyId == companyId && i.ProjectExternalId == project.ExternalId && i.Key == a.IssueKey)
                .Select(i => new { i.Key, i.ExternalId }).SingleOrDefaultAsync(ct);
            if (issue is null || issue.Key != a.IssueKey || string.IsNullOrWhiteSpace(issue.ExternalId))
                throw new RequestFailureException(404, "Authorized Jira issue not found in this project.");
            targets.Add(new(a.Operation, issue.Key, issue.ExternalId));
        }
        var result = new JiraWriteAuthority(companyId, employeeId, projectId, company.Id, personal.Id,
            company.CloudId, personal.JiraAccountId, project.ExternalId, project.Key!,
            CurrentPermissionsResponseDTO.From(actor).Revision, targets.ToArray());
        return result;
    }

    private static string? ReadText(JsonElement element, string key) =>
        element.ValueKind == JsonValueKind.Object && element.TryGetProperty(key, out var value) &&
        value.ValueKind == JsonValueKind.String ? value.GetString() : null;
}
