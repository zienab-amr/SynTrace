using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Integrations.Jira;

// Read-only planning boundary. No Jira mutation method or execution capability
// is exposed here. The next phase must persist a server-owned preview revision.
public sealed class JiraPreviewGateway(JiraWriteAuthorizationService authorization,
    EmployeePermissionReader permissions, IHttpClientFactory clients, IOptions<AiServiceOptions> options)
{
    private const int MaxResponseBytes = 256 * 1024;
    private static readonly Regex IssueKey = new("^[A-Z][A-Z0-9_]*-[1-9][0-9]*$",
        RegexOptions.CultureInvariant | RegexOptions.NonBacktracking, TimeSpan.FromMilliseconds(100));

    public async Task<object> PreviewAsync(string companyId, string employeeId,
        JiraPreviewRequest input, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(input.Instruction) || input.Instruction.Length > 2000 ||
            input.Actions is null || input.Actions.Count is < 1 or > JiraWriteOperationPolicy.MaxActionsIncludingSubtasks ||
            companyId.Length is < 1 or > 200 || employeeId.Length is < 1 or > 200 ||
            input.Actions.Any(a => a is null || (a.IssueKey is not null &&
                (a.IssueKey.Length > 64 || !IssueKey.IsMatch(a.IssueKey)))))
            throw new RequestFailureException(400, "Invalid Jira preview instruction or exact targets.");

        var selected = new JiraWriteAuthorizationRequest { ProjectId = input.ProjectId, Actions = input.Actions.ToArray() };
        var scope = await authorization.AuthorizeAsync(companyId, employeeId, selected, ct);
        var grants = await permissions.LoadAsync(companyId, employeeId, ct);
        if (grants is null || CurrentPermissionsResponseDTO.From(grants).Revision != scope.AuthorizationRevision)
            throw new RequestFailureException(409, "Jira authorization changed. Start a new preview.");

        if (scope.ProjectKey.Length > 255 ||
            scope.Targets.Any(t => t.IssueKey is not null &&
                !t.IssueKey.StartsWith(scope.ProjectKey + "-", StringComparison.Ordinal)))
            throw new RequestFailureException(409, "The selected Jira project or issue key changed.");

        // Only the authorized operations and exact selected issue keys are sent.
        // Never forward client-provided identity, scope, provider credentials,
        // previous preview JSON, or unrelated source authorization.
        var operations = scope.Targets.Select(t => t.Operation).Distinct(StringComparer.Ordinal).ToArray();
        var targets = scope.Targets.Where(t => t.IssueKey is not null)
            .GroupBy(t => t.IssueKey!, StringComparer.Ordinal)
            .ToDictionary(g => g.Key, g => g.Select(t => t.Operation).Distinct(StringComparer.Ordinal).ToArray(),
                StringComparer.Ordinal);

        var payload = new
        {
            companyId = scope.CompanyId, employeeId = scope.EmployeeId, instruction = input.Instruction.Trim(),
            featureAuthorization = new
            {
                contractVersion = 1, authorizationRevision = scope.AuthorizationRevision,
                effectivePermissions = grants.Permissions.OrderBy(p => p, StringComparer.Ordinal).ToArray(),
                sourceScopes = new { jiraProjectKeys = new[] { scope.ProjectKey } }
            },
            writeScope = new { projectKey = scope.ProjectKey, operations, targets }
        };

        var config = options.Value;
        if (string.IsNullOrWhiteSpace(config.ApiKey) ||
            !Uri.TryCreate(config.BaseUrl.TrimEnd('/') + "/internal/jira/preview", UriKind.Absolute, out var uri) ||
            uri.Scheme is not ("http" or "https") || !string.IsNullOrEmpty(uri.UserInfo) ||
            !string.IsNullOrEmpty(uri.Query) || !string.IsNullOrEmpty(uri.Fragment))
            throw new RequestFailureException(503, "Jira preview service is not configured.");

        JsonElement response;
        using (var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct))
        {
            deadline.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(config.TimeoutSeconds, 1, 180)));
            try
            {
                using var request = new HttpRequestMessage(HttpMethod.Post, uri)
                {
                    Content = JsonContent.Create(payload)
                };
                request.Headers.Add("X-Internal-Api-Key", config.ApiKey);
                // Do not retry generation automatically or log request/response contents.
                using var client = clients.CreateClient("SynTrace.JiraPreview");
                using var remote = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
                if (remote.StatusCode == HttpStatusCode.Forbidden)
                    throw new RequestFailureException(403, "Jira preview is outside the authorized scope.");
                if (remote.StatusCode == HttpStatusCode.TooManyRequests)
                    throw new RequestFailureException(429, "Jira preview service is busy.");
                if (remote.StatusCode != HttpStatusCode.OK ||
                    remote.Content.Headers.ContentLength is > MaxResponseBytes)
                    throw InvalidPreview();
                await using var stream = await remote.Content.ReadAsStreamAsync(deadline.Token);
                using var buffer = new MemoryStream();
                var bytes = new byte[8192];
                int read;
                while ((read = await stream.ReadAsync(bytes.AsMemory(), deadline.Token)) > 0)
                {
                    if (buffer.Length + read > MaxResponseBytes) throw InvalidPreview();
                    buffer.Write(bytes, 0, read);
                }
                using var json = JsonDocument.Parse(buffer.ToArray(), new JsonDocumentOptions { MaxDepth = 12 });
                response = json.RootElement.Clone();
            }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested)
            { throw new RequestFailureException(503, "Jira preview generation timed out."); }
            catch (HttpRequestException) { throw InvalidPreview(); }
            catch (IOException) { throw InvalidPreview(); }
            catch (JsonException) { throw InvalidPreview(); }
        }

        var status = Text(response, "status", 16, required: true);
        string? question = null;
        JsonElement[] proposed = [];
        int total = 0;
        if (status == "clarification")
        {
            Only(response, "status", "question");
            question = Text(response, "question", 255, required: true);
        }
        else if (status == "preview")
        {
            Only(response, "status", "projectKey", "actions");
            if (Text(response, "projectKey", 255, required: true) != scope.ProjectKey)
                throw OutOfScope();
            if (!response.TryGetProperty("actions", out var actions) || actions.ValueKind != JsonValueKind.Array ||
                actions.GetArrayLength() is < 1 or > JiraWriteOperationPolicy.MaxActionsIncludingSubtasks)
                throw InvalidPreview();
            proposed = actions.EnumerateArray().ToArray();
            // An authorized target is an exact operation/key pair, not all actions
            // on that issue. Bound multiplicity too: the model cannot silently
            // duplicate a selected comment/delete/create action.
            var available = scope.Targets.GroupBy(t => (t.Operation, t.IssueKey))
                .ToDictionary(g => g.Key, g => g.Count());
            foreach (var action in proposed)
            {
                var operation = Text(action, "operation", 16, required: true)!;
                string? key = null;
                total++;
                switch (operation)
                {
                    case "create":
                        Only(action, "operation", "summary", "workType", "description", "acceptance", "subtasks");
                        Text(action, "summary", 255, true);
                        Text(action, "workType", 255);
                        Text(action, "description", 4000);
                        ArrayOfText(action, "acceptance", 20);
                        total += ArrayOfText(action, "subtasks", 19);
                        break;
                    case "edit":
                        Only(action, "operation", "issueKey", "summary", "description");
                        var summary = Text(action, "summary", 255);
                        var description = Text(action, "description", 4000);
                        if (summary is null && description is null) throw InvalidPreview();
                        break;
                    case "assign":
                        Only(action, "operation", "issueKey", "assignee");
                        Text(action, "assignee", 255, true);
                        break;
                    case "comment":
                        Only(action, "operation", "issueKey", "body");
                        Text(action, "body", 4000, true);
                        break;
                    case "transition":
                        Only(action, "operation", "issueKey", "status");
                        Text(action, "status", 255, true);
                        break;
                    case "delete":
                        Only(action, "operation", "issueKey");
                        break;
                    default: throw OutOfScope();
                }
                if (operation != "create")
                {
                    key = Text(action, "issueKey", 64, true);
                    if (!IssueKey.IsMatch(key!)) throw InvalidPreview();
                }
                var pair = (operation, key);
                if (!available.TryGetValue(pair, out var count) || count <= 0) throw OutOfScope();
                available[pair] = count - 1;
            }
            if (total > JiraWriteOperationPolicy.MaxActionsIncludingSubtasks ||
                !JiraWriteOperationPolicy.CanProposePlan(grants,
                    proposed.Select(a => a.GetProperty("operation").GetString()!).ToArray(), total))
                throw OutOfScope();
        }
        else throw InvalidPreview();

        // Reauthorize after the remote call. No database transaction stays open
        // during model inference. A changed actor, project, target or grant fails closed.
        var current = await authorization.AuthorizeAsync(companyId, employeeId, selected, ct);
        if ((scope with { Targets = current.Targets }) != current || !scope.Targets.SequenceEqual(current.Targets))
            throw new RequestFailureException(409, "Jira authorization changed. Start a new preview.");

        return new
        {
            contractVersion = 1, status, scope.ProjectId, scope.ProjectKey, question,
            actions = proposed, totalActionsIncludingSubtasks = total,
            requiresExplicitBulkOrDestructiveConfirmation = proposed.Length > 0 &&
                JiraWriteOperationPolicy.RequiresExplicitBulkOrDestructiveConfirmation(
                    proposed.Select(a => a.GetProperty("operation").GetString()!).ToArray()),
            confirmationRequired = status == "preview",
            // No previewId/revision or confirmation capability until persistence.
            persisted = false, executionEnabled = false
        };
    }

    private static string? Text(JsonElement obj, string key, int max, bool required = false)
    {
        if (obj.ValueKind != JsonValueKind.Object) throw InvalidPreview();
        if (!obj.TryGetProperty(key, out var value))
        {
            if (required) throw InvalidPreview();
            return null;
        }
        if (value.ValueKind != JsonValueKind.String || !ValidText(value.GetString(), max))
            throw InvalidPreview();
        return value.GetString();
    }

    private static bool ValidText(string? text, int max) => !string.IsNullOrWhiteSpace(text) &&
        text.Length <= max && !text.Any(c => char.IsControl(c) && c is not ('\r' or '\n' or '\t'));

    private static int ArrayOfText(JsonElement obj, string key, int max)
    {
        if (!obj.TryGetProperty(key, out var value)) return 0;
        if (value.ValueKind != JsonValueKind.Array || value.GetArrayLength() > max ||
            value.EnumerateArray().Any(v => v.ValueKind != JsonValueKind.String || !ValidText(v.GetString(), 255)))
            throw InvalidPreview();
        return value.GetArrayLength();
    }

    private static void Only(JsonElement obj, params string[] fields)
    {
        if (obj.ValueKind != JsonValueKind.Object) throw InvalidPreview();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var field in obj.EnumerateObject())
            if (!seen.Add(field.Name) || !fields.Contains(field.Name, StringComparer.Ordinal)) throw InvalidPreview();
    }

    private static RequestFailureException InvalidPreview() => new(503, "Jira preview is unavailable or invalid.");
    private static RequestFailureException OutOfScope() => new(403, "Jira preview exceeds the authorized actions or targets.");
}
