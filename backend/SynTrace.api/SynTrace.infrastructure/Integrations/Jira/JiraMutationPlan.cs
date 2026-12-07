using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Exceptions;

namespace SynTrace.Infrastructure.Integrations.Jira;

// Internal commands are derived only from the confirmed plan and live metadata.
// Child steps refer to a prior parent result, not to a guessed Jira key.
internal sealed record JiraMutationStep(int StepIndex, int ActionIndex, string Operation,
    string Method, string Path, string? TargetIssueId, string? TargetIssueKey,
    int? ParentStepIndex, string? ExpectedTargetUpdatedAt, JsonElement? Body);
internal sealed record JiraMutationPlan(Guid PreviewId, int ConfirmedRevision, JiraWriteAuthority Authority,
    string ReviewFingerprint, string PlanFingerprint, IReadOnlyList<JiraMutationStep> Steps);

internal static class JiraMutationPlanCompiler
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly Regex NumericId = new("^[0-9]{1,64}$", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);
    private static string Id(string? id) => id is not null && NumericId.IsMatch(id) ? id :
        throw new RequestFailureException(409, "A confirmed Jira identifier is missing or invalid.");
    private static string Text(JsonElement a, string field) =>
        a.TryGetProperty(field, out var value) && value.ValueKind == JsonValueKind.String &&
        !string.IsNullOrWhiteSpace(value.GetString()) ? value.GetString()! :
        throw new RequestFailureException(409, "Confirmed Jira action is incomplete.");
    private static string? Optional(JsonElement a, string field) => a.TryGetProperty(field, out _) ? Text(a, field) : null;
    private static string[] Strings(JsonElement a, string field) => a.TryGetProperty(field, out var list)
        ? list.EnumerateArray().Select(v => v.GetString() ?? throw new RequestFailureException(409, "Invalid confirmed text.")).ToArray() : [];

    internal static JiraMutationPlan Compile(Guid id, int revision, JiraWriteAuthority scope,
        string reviewFingerprint, JsonElement[] actions, JiraPreviewReviewToken.ResolvedAction[] resolved)
    {
        if (actions.Length != resolved.Length || actions.Length is < 1 or > 20)
            throw new RequestFailureException(409, "Confirmed action count changed.");
        var steps = new List<JiraMutationStep>();
        for (var i = 0; i < actions.Length; i++)
        {
            var action = actions[i];
            var meta = resolved[i];
            var operation = Text(action, "operation");
            var key = Optional(action, "issueKey");
            var target = scope.Targets.FirstOrDefault(t => t.Operation == operation && t.IssueKey == key);
            if (target is null || meta.ActionIndex != i || meta.Operation != operation || meta.IssueKey != key)
                throw new RequestFailureException(409, "Confirmed Jira target changed.");
            string? targetId = operation == "create" ? null : Id(target.IssueId);
            if (targetId is not null && string.IsNullOrWhiteSpace(meta.TargetUpdatedAt))
                throw new RequestFailureException(409, "Review the current Jira issue before execution.");
            var path = "/rest/api/3/issue" + (targetId is null ? "" : "/" + targetId);
            void Add(string op, string method, string endpoint, object? body, int? parent = null) =>
                steps.Add(new(steps.Count, i, op, method, endpoint, targetId, key, parent,
                    meta.TargetUpdatedAt, body is null ? null : JsonSerializer.SerializeToElement(body, Json)));
            switch (operation)
            {
                case "create":
                    var fields = new Dictionary<string, object>
                    {
                        ["project"] = new { id = Id(scope.JiraProjectId) },
                        ["issuetype"] = new { id = Id(meta.IssueType?.Id) },
                        ["summary"] = Text(action, "summary")
                    };
                    var description = Optional(action, "description");
                    var acceptance = Strings(action, "acceptance");
                    if (description is not null || acceptance.Length > 0)
                        fields["description"] = Document(description, acceptance);
                    var parentIndex = steps.Count;
                    Add("create", "POST", path, new { fields });
                    foreach (var title in Strings(action, "subtasks"))
                    {
                        // Parent ID is added only from the durable result of the
                        // parent step, after live verification in JW-09.
                        Add("createSubtask", "POST", path, new
                        {
                            fields = new Dictionary<string, object>
                            {
                                ["project"] = new { id = Id(scope.JiraProjectId) },
                                ["issuetype"] = new { id = Id(meta.SubtaskType?.Id) },
                                ["summary"] = title
                            }
                        }, parentIndex);
                    }
                    break;
                case "edit":
                    var changes = new Dictionary<string, object>();
                    if (Optional(action, "summary") is { } summary) changes["summary"] = summary;
                    if (Optional(action, "description") is { } text) changes["description"] = Document(text, []);
                    if (changes.Count == 0) throw new RequestFailureException(409, "No confirmed edit fields.");
                    Add(operation, "PUT", path, new { fields = changes });
                    break;
                case "assign":
                    var account = meta.Assignee?.Id;
                    if (string.IsNullOrWhiteSpace(account)) throw new RequestFailureException(409, "Missing confirmed assignee.");
                    Add(operation, "PUT", path + "/assignee", new { accountId = account });
                    break;
                case "comment":
                    Add(operation, "POST", path + "/comment", new { body = Document(Text(action, "body"), []) });
                    break;
                case "transition":
                    Add(operation, "POST", path + "/transitions", new { transition = new { id = Id(meta.Transition?.Id) } });
                    break;
                case "delete":
                    // No implicit cascading delete of children.
                    Add(operation, "DELETE", path + "?deleteSubtasks=false", null);
                    break;
                default: throw new RequestFailureException(409, "Unsupported confirmed Jira operation.");
            }
        }
        if (steps.Count > JiraWriteOperationPolicy.MaxActionsIncludingSubtasks)
            throw new RequestFailureException(409, "Confirmed execution exceeds the action limit.");
        var fingerprint = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            Version = 1, id, revision, scope, reviewFingerprint, steps
        }, Json)));
        return new(id, revision, scope, reviewFingerprint, fingerprint, steps);
    }

    // Jira Cloud REST v3 rich text. Preserve paragraph order and blank lines;
    // never interpret model output as HTML/ADF instructions.
    private static object Document(string? text, string[] acceptance)
    {
        static object Paragraph(string line) => new
        {
            type = "paragraph",
            content = line.Length == 0 ? Array.Empty<object>() : new object[] { new { type = "text", text = line } }
        };
        var content = new List<object>();
        if (text is not null)
            content.AddRange(text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n').Select(Paragraph));
        if (acceptance.Length > 0)
        {
            content.Add(new { type = "heading", attrs = new { level = 3 },
                content = new[] { new { type = "text", text = "Acceptance criteria" } } });
            content.Add(new { type = "bulletList", content = acceptance.Select(a => new
            {
                type = "listItem", content = a.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n').Select(Paragraph).ToArray()
            }).ToArray() });
        }
        if (content.Count == 0) content.Add(Paragraph(""));
        return new { type = "doc", version = 1, content };
    }
}
