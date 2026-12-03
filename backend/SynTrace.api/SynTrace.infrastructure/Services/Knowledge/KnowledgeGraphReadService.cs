using System.Data;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Contracts.Knowledge;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.GitHub;
using SynTrace.Domain.Entities.Knowledge;
using SynTrace.Domain.Enums;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Knowledge;

/// <summary>Read-only gateway. SQL determines current authority; the internal AI
/// service supplies scoped graph data. Never fall back to an unrestricted graph.
/// No database transaction is held while calling the AI service.</summary>
public sealed class KnowledgeGraphReadService(SynTraceDbContext db, ICurrentTenant tenant,
    ICurrentEmployee employee, EmployeePermissionReader permissions, IHttpClientFactory clients,
    IOptions<AiServiceOptions> options, ILogger<KnowledgeGraphReadService> logger)
{
    public const string HttpClientName = "SynTrace.KnowledgeGraph";
    private const int MaxResponseBytes = 2_000_000;
    private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web);
    private static readonly HashSet<string> NodeTypes = new(StringComparer.Ordinal)
    {
        "project", "jira_project", "jira_issue", "jira_bug", "jira_sprint",
        "github_repository", "github_commit", "github_pull_request", "github_file",
        "documentation", "requirement", "meeting"
    };
    private static readonly HashSet<string> EdgeTypes = new(StringComparer.Ordinal)
    {
        "contains", "belongs_to", "assigned_to", "parent_of", "relates_to",
        "blocks", "depends_on", "references", "implements", "changes",
        "includes", "maps_to", "derived_from", "evidence_for"
    };

    public async Task<KnowledgeGraphDTO> ReadAsync(KnowledgeGraphQuery query, string? rootNodeId, CancellationToken ct)
    {
        var projectId = Normalize(query.ProjectId, 450);
        var search = Normalize(query.Search, 200);
        var type = Normalize(query.NodeType, 32);
        if (type is not null && !NodeTypes.Contains(type))
            throw new RequestFailureException(400, "Unsupported graph node type.");
        if (query.Limit is < 1 or > 200 || query.Depth is < 1 or > 2 ||
            (rootNodeId is not null && !ValidText(rootNodeId, 512)))
            throw new RequestFailureException(400, "Invalid graph limit, depth or node ID.");

        KnowledgeGraphScope scope;
        await using (var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct))
        {
            scope = await ReadScopeAsync(projectId, ct);
            await tx.CommitAsync(ct);
        }
        var revision = Revision(scope);
        var request = new KnowledgeGraphGatewayRequest(1, revision, scope, search, type,
            rootNodeId, query.Limit, query.Depth);
        var response = await CallGraphAsync(request, ct);
        if (response is null)
            return Unavailable("graphServiceUnavailable");

        await using var readTx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var current = await ReadScopeAsync(projectId, ct);
        if (!string.Equals(revision, Revision(current), StringComparison.Ordinal))
            throw new RequestFailureException(403, "Graph authorization changed. Refresh and retry.");

        if (response.ContractVersion != 1 || response.CompanyId != scope.CompanyId ||
            response.EmployeeId != scope.EmployeeId || response.ScopeRevision != revision ||
            response.State is not ("available" or "partial") ||
            response.Nodes is null || response.Edges is null ||
            response.Nodes.Length > query.Limit || response.Edges.Length > query.Limit * 4)
            return Unavailable("invalidGraphResponse");

        // Validate published version provenance against current SQL. Pending,
        // withdrawn and replaced knowledge versions never become graph cards.
        var sourceIds = response.Nodes.Where(n => n?.SourceId is not null)
            .Select(n => n.SourceId!.Value).Distinct().ToArray();
        var published = await (from source in db.Set<KnowledgeSource>().AsNoTracking()
            join version in db.Set<KnowledgeSourceVersion>().AsNoTracking()
                on new { SourceId = source.Id, Number = source.PublishedVersion }
                equals new { version.SourceId, Number = (int?)version.Number }
            join project in db.Projects.IgnoreQueryFilters().AsNoTracking()
                on source.ProjectId equals project.ProjectId
            where source.CompanyId == scope.CompanyId && project.CompanyId == scope.CompanyId &&
                project.ClientId == source.ClientId && !source.Withdrawn &&
                version.Status == KnowledgeSourceStatus.Published && sourceIds.Contains(source.Id)
            select new { source.Id, source.ProjectId, source.Kind, version.Number }).ToListAsync(ct);

        bool Contains(string[] ids, string? id) => id is not null && ids.Contains(id, StringComparer.Ordinal);
        bool Authorized(KnowledgeGraphGatewayNode node)
        {
            if (!NodeTypes.Contains(node.Type) || !ValidText(node.Id, 512) ||
                !ValidText(node.Label, 500) || (node.SubLabel is not null && !ValidText(node.SubLabel, 500)))
                return false;

            if (node.Type == "project")
                return Contains(scope.ProjectIds, node.ProjectId);
            if (node.Type is "jira_project" or "jira_issue" or "jira_bug" or "jira_sprint")
                return Contains(scope.JiraProjectKeys, node.JiraProjectKey);
            if (node.Type is "github_repository" or "github_commit" or "github_pull_request")
                return Contains(scope.GitHubActivityBindingIds, node.BindingId);
            if (node.Type == "github_file")
                return Contains(scope.GitHubCodeBindingIds, node.BindingId);

            var allowed = node.Type switch
            {
                "documentation" => scope.DocumentationProjectIds,
                "requirement" => scope.RequirementsProjectIds,
                "meeting" => scope.MeetingProjectIds,
                _ => Array.Empty<string>()
            };
            var kind = node.Type switch
            {
                "documentation" => KnowledgeSourceKind.Documentation,
                "requirement" => KnowledgeSourceKind.Requirements,
                "meeting" => KnowledgeSourceKind.MeetingNotes,
                _ => (KnowledgeSourceKind)0
            };
            return Contains(allowed, node.ProjectId) && published.Any(s =>
                s.Id == node.SourceId && s.Number == node.SourceVersion &&
                s.ProjectId == node.ProjectId && s.Kind == kind);
        }

        // Reject the whole response if provenance is invalid. Partial redaction
        // could expose unauthorized topology through counts, ordering or labels.
        var nodes = new Dictionary<string, KnowledgeGraphGatewayNode>(StringComparer.Ordinal);
        foreach (var node in response.Nodes)
            if (node is null || !Authorized(node) || !nodes.TryAdd(node.Id, node))
                return Unavailable("invalidGraphResponse");
        if (rootNodeId is not null && !nodes.ContainsKey(rootNodeId))
            throw new RequestFailureException(404, "Graph node not found.");

        var edges = new HashSet<KnowledgeGraphEdgeDTO>();
        foreach (var edge in response.Edges)
        {
            if (edge is null || edge.SourceId is null || edge.TargetId is null ||
                !nodes.ContainsKey(edge.SourceId) || !nodes.ContainsKey(edge.TargetId) ||
                !EdgeTypes.Contains(edge.Type))
                return Unavailable("invalidGraphResponse");
            edges.Add(new(edge.SourceId, edge.TargetId, edge.Type));
        }
        // Count only edges returned in this authorized subgraph, never hidden degrees.
        var degrees = nodes.Keys.ToDictionary(id => id, _ => 0, StringComparer.Ordinal);
        foreach (var edge in edges)
        {
            degrees[edge.SourceId]++;
            if (edge.SourceId != edge.TargetId) degrees[edge.TargetId]++;
        }
        var result = new KnowledgeGraphDTO(response.State,
            nodes.Values.OrderBy(n => n.Id, StringComparer.Ordinal)
                .Select(n => new KnowledgeGraphNodeDTO(n.Id, n.Type, n.Label, n.SubLabel, degrees[n.Id])).ToArray(),
            edges.OrderBy(e => e.SourceId, StringComparer.Ordinal).ThenBy(e => e.TargetId, StringComparer.Ordinal)
                .ThenBy(e => e.Type, StringComparer.Ordinal).ToArray(), response.Limited);
        await readTx.CommitAsync(ct);
        return result;
    }

    private async Task<KnowledgeGraphScope> ReadScopeAsync(string? selected, CancellationToken ct)
    {
        var company = tenant.CompanyId;
        var actor = employee.EmployeeId;
        var snapshot = await permissions.LoadAsync(company, actor, ct);
        if (snapshot is null || !snapshot.Allows(PermissionKeys.KnowledgeGraph.Read) ||
            !snapshot.Allows(PermissionKeys.Projects.Read))
            throw new RequestFailureException(403, "Knowledge graph access is restricted.");
        var all = snapshot.Allows(PermissionKeys.Projects.AccessAll);
        var projects = db.Projects.IgnoreQueryFilters().AsNoTracking()
            .Where(p => p.CompanyId == company &&
                (all || p.EmployeeProjects.Any(m => m.CompanyId == company && m.EmployeeId == actor)));
        if (selected is not null)
        {
            if (!await projects.AnyAsync(p => p.ProjectId == selected, ct))
                throw new RequestFailureException(404, "Project not found.");
            projects = projects.Where(p => p.ProjectId == selected);
        }
        var projectIds = Sort(await projects.Select(p => p.ProjectId).ToArrayAsync(ct));
        if (selected is not null && !projectIds.Contains(selected, StringComparer.Ordinal))
            throw new RequestFailureException(404, "Project not found.");

        var jira = snapshot.Allows(PermissionKeys.Jira.Read)
            ? await db.JiraConnections.AsNoTracking().Where(c => c.CompanyId == company &&
                c.status && c.JiraConnectionType == JiraConnectionType.Company)
                .Select(c => new { c.Id, c.CloudId }).SingleOrDefaultAsync(ct) : null;
        var jiraProjects = db.JiraProjects.IgnoreQueryFilters().AsNoTracking()
            .Where(j => j.CompanyId == company && j.Key != null);
        if (!all || selected is not null)
            jiraProjects = jiraProjects.Where(j => projects.Any(p => p.JiraProjectId == j.Id));
        var jiraKeys = jira is null ? [] : Sort(await jiraProjects.Select(j => j.Key!).ToArrayAsync(ct));

        var readActivity = snapshot.Allows(PermissionKeys.GitHub.ReadActivity);
        var readCode = snapshot.Allows(PermissionKeys.GitHub.ReadCode);
        var bindings = !readActivity && !readCode ? Array.Empty<string>() : Sort(await (
            from b in db.Set<GitHubRepositoryBinding>().AsNoTracking()
            join c in db.Set<GitHubConnection>().AsNoTracking() on b.CompanyId equals c.CompanyId
            join s in db.Set<GitHubRepositorySync>().AsNoTracking() on b.Id equals s.BindingId
            where b.CompanyId == company && b.IsActive && c.IsActive && !c.IsSuspended &&
                b.InstallationId == c.InstallationId && !s.Revoked && projects.Any(p => p.ProjectId == b.ProjectId)
            select b.Id).ToArrayAsync(ct));
        var publication = await db.Set<KnowledgePublicationChange>().IgnoreQueryFilters()
            .Where(c => c.CompanyId == company).MaxAsync(c => (long?)c.Id, ct) ?? 0;
        return new(company, actor, CurrentPermissionsResponseDTO.From(snapshot).Revision, selected,
            projectIds, jira?.Id, jira?.CloudId, jiraKeys,
            readActivity ? bindings : [], readCode ? bindings : [],
            snapshot.Allows(PermissionKeys.Documentation.ReadApproved) ? projectIds : [],
            snapshot.Allows(PermissionKeys.Requirements.ReadApproved) ? projectIds : [],
            snapshot.Allows(MeetingPermission.ReadApproved) ? projectIds : [], publication);
    }

    private async Task<KnowledgeGraphGatewayResponse?> CallGraphAsync(KnowledgeGraphGatewayRequest request,
        CancellationToken ct)
    {
        var config = options.Value;
        if (string.IsNullOrWhiteSpace(config.BaseUrl) || string.IsNullOrWhiteSpace(config.ApiKey))
            return null;
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(20));
        try
        {
            using var message = new HttpRequestMessage(HttpMethod.Post,
                config.BaseUrl.TrimEnd('/') + "/internal/graph/read") { Content = JsonContent.Create(request) };
            message.Headers.Add("X-Internal-Api-Key", config.ApiKey);
            message.Headers.Add("X-Correlation-Id", Guid.NewGuid().ToString("N"));
            using var response = await clients.CreateClient(HttpClientName).SendAsync(message,
                HttpCompletionOption.ResponseHeadersRead, timeout.Token);
            if (!response.IsSuccessStatusCode) return null;
            if (response.Content.Headers.ContentLength > MaxResponseBytes) return null;
            await using var stream = await response.Content.ReadAsStreamAsync(timeout.Token);
            using var buffer = new MemoryStream();
            var chunk = new byte[8192];
            int read;
            while ((read = await stream.ReadAsync(chunk.AsMemory(), timeout.Token)) != 0)
            {
                if (buffer.Length + read > MaxResponseBytes) return null;
                await buffer.WriteAsync(chunk.AsMemory(0, read), timeout.Token);
            }
            return JsonSerializer.Deserialize<KnowledgeGraphGatewayResponse>(buffer.ToArray(), JsonOptions);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested) { return null; }
        catch (Exception ex) when (ex is HttpRequestException or JsonException or IOException or InvalidOperationException)
        {
            logger.LogWarning("Knowledge graph request failed ({ErrorType}).", ex.GetType().Name);
            return null;
        }
    }

    private static string Revision(KnowledgeGraphScope scope) =>
        Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(scope)));
    private static string[] Sort(IEnumerable<string> values) =>
        values.Distinct(StringComparer.Ordinal).OrderBy(x => x, StringComparer.Ordinal).ToArray();
    private static bool ValidText(string? value, int max) =>
        !string.IsNullOrWhiteSpace(value) && value.Length <= max && !value.Any(char.IsControl);
    private static string? Normalize(string? value, int max)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        value = value.Trim();
        if (!ValidText(value, max)) throw new RequestFailureException(400, "Invalid graph filter.");
        return value;
    }
    private static KnowledgeGraphDTO Unavailable(string reason) => new("unavailable", [], [], false, reason);
}
