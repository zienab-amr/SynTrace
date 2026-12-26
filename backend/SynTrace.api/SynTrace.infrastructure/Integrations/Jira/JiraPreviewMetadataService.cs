using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.Exceptions;

namespace SynTrace.Infrastructure.Integrations.Jira;

public sealed record JiraMetadataChoice(string Id, string Name, string? Destination = null, string? DestinationId = null);
public sealed record JiraMetadataField(string Key, string Name, bool Required, bool HasDefaultValue, bool CanSet);
public sealed record JiraMetadataBlocker(string Code, string? Field = null, string? Detail = null);
public sealed record JiraActionMetadata(int ActionIndex, string Operation, string? IssueKey,
    string? IssueTypeId, string? SubtaskTypeId, string? AssigneeAccountId, string? TransitionId,
    IReadOnlyList<JiraMetadataChoice> IssueTypes, IReadOnlyList<JiraMetadataChoice> SubtaskTypes,
    IReadOnlyList<JiraMetadataChoice> Assignees, IReadOnlyList<JiraMetadataChoice> Transitions,
    IReadOnlyList<JiraMetadataField> Fields, IReadOnlyList<JiraMetadataField> SubtaskFields,
    IReadOnlyList<JiraMetadataBlocker> Blockers, bool AssigneeSearchLimited,
    string? AssigneeSearch = null, int? NextAssigneeStartAt = null,
    string? TargetUpdatedAt = null, string? TargetSummary = null);

// Only reads Jira. Metadata observations are not authorization to execute.
// Future confirmation must resolve the same stored revision and choices again.
public sealed class JiraPreviewMetadataService(JiraApiClient jira)
{
    private const int PageSize = 50;
    private const int MaxMetadataItems = 500;
    private sealed record IssueType(string Id, string Name, bool Subtask, int? HierarchyLevel);

    internal async Task<IReadOnlyList<JiraActionMetadata>> ResolveAsync(JiraWriteAuthority scope,
        JsonElement[] actions, IReadOnlyList<JiraPreviewActionChoice> choices, CancellationToken ct)
    {
        if (choices is null || choices.Count > 20 || choices.Any(c => c is null ||
            c.ActionIndex < 0 || c.ActionIndex >= actions.Length || c.AssigneeStartAt is < 0 or > 999 ||
            new[] { c.IssueTypeId, c.SubtaskTypeId, c.AssigneeAccountId, c.TransitionId, c.AssigneeSearch }
                .Any(v => v is not null && (string.IsNullOrWhiteSpace(v) || v.Any(char.IsControl)))) ||
            choices.Select(c => c.ActionIndex).Distinct().Count() != choices.Count)
            throw new RequestFailureException(400, "Invalid Jira metadata selections.");

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromMinutes(2));
        try
        {
            var results = new List<JiraActionMetadata>();
            var choiceByIndex = choices.ToDictionary(c => c.ActionIndex);
            List<IssueType>? types = null;
            var createFields = new Dictionary<string, List<JiraMetadataField>>(StringComparer.Ordinal);
            var connection = scope.PersonalConnectionId;
            var projectPath = "/rest/api/3/issue/createmeta/" + Escape(scope.JiraProjectId) + "/issuetypes";

            for (var index = 0; index < actions.Length; index++)
            {
                var action = actions[index];
                var operation = Text(action, "operation") ?? throw InvalidMetadata();
                var key = Text(action, "issueKey");
                var target = scope.Targets.FirstOrDefault(t => t.Operation == operation && t.IssueKey == key)
                    ?? throw new RequestFailureException(409, "Stored Jira target is no longer authorized.");
                var choice = choiceByIndex.GetValueOrDefault(index) ?? new JiraPreviewActionChoice { ActionIndex = index };
                if ((operation != "create" && (choice.IssueTypeId is not null || choice.SubtaskTypeId is not null)) ||
                    (operation != "assign" && (choice.AssigneeAccountId is not null ||
                        choice.AssigneeSearch is not null || choice.AssigneeStartAt != 0)) ||
                    (operation != "transition" && choice.TransitionId is not null))
                    throw new RequestFailureException(400, "Selection does not apply to this action.");

                var blockers = new List<JiraMetadataBlocker>();
                List<JiraMetadataChoice> issueChoices = [], subChoices = [], assignees = [], transitions = [];
                List<JiraMetadataField> fields = [], subFields = [];
                string? issueTypeId = null, subtaskTypeId = null, accountId = null, transitionId = null, search = null;
                int? nextSearch = null;
                bool searchLimited = false;
                string issuePath = "/rest/api/3/issue/" + Escape(target.IssueId ?? "");
                string? targetUpdated = null, targetSummary = null;
                if (operation != "create")
                {
                    var targetFields = operation == "delete" ? "updated,summary,project,subtasks" : "updated,summary,project";
                    var issue = await Read(connection, issuePath + "?fields=" + targetFields, deadline.Token);
                    if (Text(issue, "id") != target.IssueId || Text(issue, "key") != key ||
                        !issue.TryGetProperty("fields", out var issueFields) ||
                        !issueFields.TryGetProperty("project", out var mapped) ||
                        Text(mapped, "id") != scope.JiraProjectId)
                        throw new RequestFailureException(409, "The reviewed Jira target changed.");
                    targetUpdated = RequiredText(issueFields, "updated");
                    targetSummary = RequiredText(issueFields, "summary");
                    if (operation == "delete")
                    {
                        // Never infer that an omitted or malformed field means no children.
                        // No cascade is supported; Jira must also enforce deleteSubtasks=false.
                        if (!issueFields.TryGetProperty("subtasks", out var children) ||
                            children.ValueKind != JsonValueKind.Array)
                            blockers.Add(new("deleteSubtasksUnverified"));
                        else if (children.GetArrayLength() != 0)
                            blockers.Add(new("deleteHasSubtasks"));
                        // Reject a delete mixed with any other operation on this same target.
                        // The user must review a new, unambiguous plan instead.
                        if (actions.Count(a => Text(a, "issueKey") == key) != 1)
                            blockers.Add(new("conflictingDeleteTarget"));
                    }
                }

                async Task<List<JiraMetadataField>> CreateFields(string id)
                {
                    if (createFields.TryGetValue(id, out var cached)) return cached;
                    var rows = await ReadPages(connection, projectPath + "/" + Escape(id), "fields", deadline.Token);
                    var result = rows.Select(f => Field(f, Text(f, "fieldId") ?? Text(f, "key") ??
                        throw InvalidMetadata())).ToList();
                    EnsureUniqueFields(result);
                    createFields[id] = result;
                    return result;
                }

                switch (operation)
                {
                    case "create":
                    {
                        if (types is null)
                        {
                            var rows = await ReadPages(connection, projectPath, "issueTypes", deadline.Token);
                            types = rows.Select(x => new IssueType(RequiredText(x, "id"), RequiredText(x, "name"),
                                RequiredBool(x, "subtask"), Number(x, "hierarchyLevel"))).ToList();
                            if (types.Select(x => x.Id).Distinct(StringComparer.Ordinal).Count() != types.Count)
                                throw InvalidMetadata();
                        }
                        var parentTypes = types.Where(t => !t.Subtask).ToArray();
                        issueChoices = parentTypes.Select(t => new JiraMetadataChoice(t.Id, t.Name)).ToList();
                        var parent = SelectType(parentTypes, choice.IssueTypeId, Text(action, "workType"));
                        if (parent is null)
                            blockers.Add(new("issueTypeSelectionRequired", Detail: Text(action, "workType")));
                        else
                        {
                            issueTypeId = parent.Id;
                            fields = await CreateFields(parent.Id);
                            var supplied = new HashSet<string>(["project", "issuetype", "summary"], StringComparer.Ordinal);
                            if (Text(action, "description") is not null || Count(action, "acceptance") > 0)
                                supplied.Add("description");
                            supplied.Add("labels");
                            CheckCreate(fields, supplied, blockers, "parent");
                        }

                        if (Count(action, "subtasks") > 0)
                        {
                            // Do not attach subtasks to an Epic/higher hierarchy level.
                            if (parent is not null && parent.HierarchyLevel != 0)
                                blockers.Add(new("subtaskParentHierarchyUnverified"));
                            var childTypes = types.Where(t => t.Subtask).ToArray();
                            subChoices = childTypes.Select(t => new JiraMetadataChoice(t.Id, t.Name)).ToList();
                            var child = SelectType(childTypes, choice.SubtaskTypeId, null);
                            if (child is null) blockers.Add(new("subtaskTypeSelectionRequired"));
                            else
                            {
                                subtaskTypeId = child.Id;
                                subFields = await CreateFields(child.Id);
                                CheckCreate(subFields, new HashSet<string>(["project", "issuetype", "summary", "parent", "labels"],
                                    StringComparer.Ordinal), blockers, "subtask");
                            }
                        }
                        else if (choice.SubtaskTypeId is not null)
                            throw new RequestFailureException(400, "This action has no subtasks.");
                        break;
                    }
                    case "edit":
                    {
                        var data = await Read(connection, issuePath + "/editmeta", deadline.Token);
                        fields = ObjectFields(data, "fields");
                        foreach (var field in new[] { "summary", "description" })
                            if (Text(action, field) is not null && !fields.Any(f => f.Key == field && f.CanSet))
                                blockers.Add(new("fieldNotEditable", field));
                        break;
                    }
                    case "assign":
                    {
                        // Search by display text, but never resolve an identity from
                        // a name alone (including a single or partial search match).
                        search = choice.AssigneeSearch ?? RequiredText(action, "assignee");
                        if (search.Length > 255 || choice.AssigneeAccountId is { Length: > 255 })
                            throw new RequestFailureException(400, "Invalid assignee selection.");
                        var basePath = "/rest/api/3/user/assignable/search?issueId=" + Escape(target.IssueId!);
                        if (choice.AssigneeAccountId is { } requestedAccount)
                        {
                            var exact = await Read(connection, basePath + "&accountId=" + Escape(requestedAccount) +
                                "&maxResults=50", deadline.Token);
                            assignees = Users(exact);
                            var match = assignees.SingleOrDefault(a => a.Id == requestedAccount);
                            if (match is null) blockers.Add(new("assigneeNotCurrentlyAssignable"));
                            else accountId = match.Id;
                        }
                        else
                        {
                            var size = Math.Min(100, 1000 - choice.AssigneeStartAt);
                            var found = await Read(connection, basePath + "&query=" + Escape(search) +
                                "&startAt=" + choice.AssigneeStartAt + "&maxResults=" + size, deadline.Token);
                            assignees = Users(found);
                            // Jira filters each window; a short page is not the last page.
                            nextSearch = choice.AssigneeStartAt + size < 1000 ? choice.AssigneeStartAt + size : null;
                            searchLimited = true;
                            blockers.Add(new("assigneeSelectionRequired"));
                        }
                        break;
                    }
                    case "transition":
                    {
                        var data = await Read(connection, issuePath + "/transitions?expand=transitions.fields", deadline.Token);
                        var rows = Array(data, "transitions").Where(t => !t.TryGetProperty("isAvailable", out var available) ||
                                available.ValueKind == JsonValueKind.True).ToArray();
                        if (rows.Length > MaxMetadataItems) throw InvalidMetadata();
                        transitions = rows.Select(t =>
                        {
                            if (!t.TryGetProperty("to", out var to)) throw InvalidMetadata();
                            return new JiraMetadataChoice(RequiredText(t, "id"), RequiredText(t, "name"),
                                RequiredText(to, "name"), RequiredText(to, "id"));
                        }).ToList();
                        var requestedStatus = RequiredText(action, "status");
                        var matches = transitions.Where(t => choice.TransitionId is not null
                            ? t.Id == choice.TransitionId
                            : string.Equals(t.Destination, requestedStatus, StringComparison.OrdinalIgnoreCase) ||
                              string.Equals(t.Name, requestedStatus, StringComparison.OrdinalIgnoreCase)).ToArray();
                        if (matches.Length != 1) blockers.Add(new("transitionSelectionRequired", Detail: requestedStatus));
                        else
                        {
                            transitionId = matches[0].Id;
                            var selected = rows.Single(t => Text(t, "id") == transitionId);
                            fields = ObjectFields(selected, "fields");
                            foreach (var f in fields.Where(f => f.Required))
                                blockers.Add(new("transitionRequiredField", f.Key, f.Name));
                        }
                        break;
                    }
                    case "comment":
                    case "delete":
                        // Delete child and conflict checks were performed on the live target above.
                        break;
                    default: throw InvalidMetadata();
                }
                results.Add(new(index, operation, key, issueTypeId, subtaskTypeId, accountId, transitionId,
                    issueChoices, subChoices, assignees, transitions, fields, subFields, blockers,
                    searchLimited, search, nextSearch, targetUpdated, targetSummary));
            }
            return results;
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        { throw new RequestFailureException(503, "Jira metadata lookup timed out."); }
        catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.Unauthorized)
        { throw new RequestFailureException(409, "Reconnect your personal Jira account."); }
        catch (HttpRequestException ex) when (ex.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.NotFound)
        { throw new RequestFailureException(403, "Current Jira metadata is not accessible to your account."); }
        catch (HttpRequestException) { throw InvalidMetadata(); }
        catch (CryptographicException)
        { throw new RequestFailureException(409, "Reconnect your personal Jira account."); }
        catch (InvalidOperationException) { throw InvalidMetadata(); }
        catch (JsonException) { throw InvalidMetadata(); }
    }

    // Separate read-only entry point for the existing meeting company-connection
    // policy. It does not fabricate a personal JiraWriteAuthority or authorize writes.
    internal sealed record MeetingCreateMetadata(string? ParentId, string? SubtaskId,
        JiraMetadataChoice[] ParentChoices, JiraMetadataChoice[] SubtaskChoices,
        JiraMetadataField[] ParentFields, JiraMetadataField[] SubtaskFields, JiraMetadataBlocker[] Blockers);

    internal async Task<MeetingCreateMetadata> ResolveMeetingCreateAsync(string connection, string projectId,
        string? parentTypeId, string? subtaskTypeId, bool hasSubtasks, CancellationToken ct,
        bool allChildrenAssigned = false, bool allChildrenHaveTags = false)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromMinutes(2));
        var path = "/rest/api/3/issue/createmeta/" + Escape(projectId) + "/issuetypes";
        try
        {
            var types = (await ReadPages(connection, path, "issueTypes", deadline.Token))
                .Select(x => new IssueType(RequiredText(x, "id"), RequiredText(x, "name"),
                    RequiredBool(x, "subtask"), Number(x, "hierarchyLevel"))).ToArray();
            if (types.Select(x => x.Id).Distinct(StringComparer.Ordinal).Count() != types.Length)
                throw InvalidMetadata();
            var parents = types.Where(t => !t.Subtask && (!hasSubtasks || t.HierarchyLevel == 0)).ToArray();
            var children = types.Where(t => t.Subtask).ToArray();
            var parent = SelectType(parents, parentTypeId, null);
            var child = hasSubtasks ? SelectType(children, subtaskTypeId, null) : null;
            var blockers = new List<JiraMetadataBlocker>();
            if (parent is null) blockers.Add(new("issueTypeSelectionRequired"));
            if (hasSubtasks && child is null) blockers.Add(new("subtaskTypeSelectionRequired"));
            if (!hasSubtasks && subtaskTypeId is not null)
                throw new RequestFailureException(400, "This draft has no subtasks.");
            async Task<JiraMetadataField[]> Fields(IssueType type)
            {
                var rows = await ReadPages(connection, path + "/" + Escape(type.Id), "fields", deadline.Token);
                var fields = rows.Select(f => Field(f, Text(f, "fieldId") ?? Text(f, "key") ??
                    throw InvalidMetadata())).OrderBy(f => f.Key, StringComparer.Ordinal).ToList();
                EnsureUniqueFields(fields);
                var supplied = new HashSet<string>(type.Subtask
                    ? new[] { "project", "issuetype", "summary", "labels", "parent" }
                    : new[] { "project", "issuetype", "summary", "labels", "description" }, StringComparer.Ordinal);
                if (type.Subtask && allChildrenAssigned) supplied.Add("assignee");
                if (type.Subtask && allChildrenHaveTags) supplied.Add("description");
                CheckCreate(fields, supplied, blockers, type.Subtask ? "subtask" : "parent");
                return fields.ToArray();
            }
            var parentFields = parent is null ? [] : await Fields(parent);
            var childFields = child is null ? [] : await Fields(child);
            return new(parent?.Id, child?.Id,
                parents.Select(t => new JiraMetadataChoice(t.Id, t.Name)).OrderBy(t => t.Id, StringComparer.Ordinal).ToArray(),
                children.Select(t => new JiraMetadataChoice(t.Id, t.Name)).OrderBy(t => t.Id, StringComparer.Ordinal).ToArray(),
                parentFields, childFields, blockers.ToArray());
        }
        catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.Unauthorized)
        { throw new RequestFailureException(409, "Reconnect the company Jira account."); }
        catch (HttpRequestException ex) when (ex.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.NotFound)
        { throw new RequestFailureException(403, "The company Jira account cannot access create metadata."); }
        catch (HttpRequestException) { throw InvalidMetadata(); }
        catch (CryptographicException) { throw new RequestFailureException(409, "Reconnect the company Jira account."); }
        catch (InvalidOperationException) { throw InvalidMetadata(); }
        catch (JsonException) { throw InvalidMetadata(); }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested) { throw InvalidMetadata(); }
    }

    internal async Task<JiraMetadataChoice[]> ReadMeetingAssignableUsersAsync(string connection, string projectId,
        string? accountId, string? search, int startAt, CancellationToken ct)
    {
        var path = "/rest/api/3/user/assignable/search?projectKeyOrId=" + Escape(projectId);
        path += accountId is not null ? "&accountId=" + Escape(accountId) + "&maxResults=100" :
            "&query=" + Escape(search ?? "") + "&startAt=" + startAt + "&maxResults=50";
        try
        {
            var data = await Read(connection, path, ct);
            return Users(data).Where(u => u.Id.Length <= 255 && !u.Id.Any(char.IsControl))
                .OrderBy(u => u.Name, StringComparer.Ordinal).ThenBy(u => u.Id, StringComparer.Ordinal).ToArray();
        }
        catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.Unauthorized)
        { throw new RequestFailureException(409, "Reconnect the company Jira account."); }
        catch (HttpRequestException ex) when (ex.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.NotFound)
        { throw new RequestFailureException(403, "Assignable Jira users are not accessible."); }
        catch (HttpRequestException) { throw InvalidMetadata(); }
        catch (CryptographicException) { throw new RequestFailureException(409, "Reconnect the company Jira account."); }
        catch (InvalidOperationException) { throw InvalidMetadata(); }
        catch (JsonException) { throw InvalidMetadata(); }
    }

    private static IssueType? SelectType(IReadOnlyList<IssueType> candidates, string? id, string? name)
    {
        var matches = candidates.Where(t => id is not null ? t.Id == id :
            name is null || string.Equals(t.Name, name, StringComparison.OrdinalIgnoreCase)).ToArray();
        return matches.Length == 1 ? matches[0] : null;
    }

    private static void CheckCreate(List<JiraMetadataField> fields, HashSet<string> supplied,
        List<JiraMetadataBlocker> blockers, string context)
    {
        // Project, issue type and parent are structural fields. Do not require
        // that Jira lists them as editable screen fields.
        foreach (var key in supplied.Where(k => k is "summary" or "description" or "labels"))
            if (!fields.Any(f => f.Key == key && f.CanSet))
                blockers.Add(new("createFieldNotSettable", key, context));
        foreach (var f in fields.Where(f => f.Required && !f.HasDefaultValue && !supplied.Contains(f.Key)))
            blockers.Add(new("missingRequiredField", f.Key, context + ": " + f.Name));
    }

    private async Task<JsonElement> Read(string connection, string path, CancellationToken ct)
    {
        using var doc = await jira.SendAsync(connection, HttpMethod.Get, path, cancellationToken: ct);
        return doc?.RootElement.Clone() ?? throw InvalidMetadata();
    }

    private async Task<List<JsonElement>> ReadPages(string connection, string path, string property, CancellationToken ct)
    {
        List<JsonElement> rows = [];
        int start = 0;
        while (start < MaxMetadataItems)
        {
            var data = await Read(connection, path + "?startAt=" + start + "&maxResults=" + PageSize, ct);
            var page = Array(data, property);
            var total = Number(data, "total");
            if (Number(data, "startAt") != start || total is < 0 or > MaxMetadataItems ||
                page.Length > PageSize || rows.Count + page.Length > MaxMetadataItems)
                throw InvalidMetadata();
            rows.AddRange(page);
            if (total.HasValue)
            {
                if (rows.Count == total.Value) return rows;
                if (rows.Count > total.Value || page.Length == 0) throw InvalidMetadata();
            }
            else if (Flag(data, "isLast")) return rows;
            else if (page.Length == 0) throw InvalidMetadata();
            start += page.Length;
        }
        throw InvalidMetadata();
    }

    private static List<JiraMetadataChoice> Users(JsonElement data)
    {
        if (data.ValueKind != JsonValueKind.Array || data.GetArrayLength() > 100) throw InvalidMetadata();
        return data.EnumerateArray().Where(u => Flag(u, "active"))
            .Select(u => new JiraMetadataChoice(RequiredText(u, "accountId"), RequiredText(u, "displayName")))
            .DistinctBy(u => u.Id, StringComparer.Ordinal).ToList();
    }

    private static List<JiraMetadataField> ObjectFields(JsonElement data, string key)
    {
        if (!data.TryGetProperty(key, out var value) || value.ValueKind != JsonValueKind.Object)
            throw InvalidMetadata();
        var fields = value.EnumerateObject().Select(p => Field(p.Value, p.Name)).ToList();
        if (fields.Count > MaxMetadataItems) throw InvalidMetadata();
        EnsureUniqueFields(fields);
        return fields;
    }

    private static JiraMetadataField Field(JsonElement field, string key) =>
        new(key, RequiredText(field, "name"), RequiredBool(field, "required"), Flag(field, "hasDefaultValue"),
            field.TryGetProperty("operations", out var ops) && ops.ValueKind == JsonValueKind.Array &&
            ops.EnumerateArray().Any(v => v.ValueKind == JsonValueKind.String && v.GetString() == "set"));

    private static void EnsureUniqueFields(List<JiraMetadataField> fields)
    {
        if (fields.Select(f => f.Key).Distinct(StringComparer.Ordinal).Count() != fields.Count) throw InvalidMetadata();
    }
    private static string Escape(string value) => Uri.EscapeDataString(value);
    private static string? Text(JsonElement e, string key) => e.ValueKind == JsonValueKind.Object &&
        e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
    private static string RequiredText(JsonElement e, string key) =>
        Text(e, key) is { Length: > 0 } value ? value : throw InvalidMetadata();
    private static bool Flag(JsonElement e, string key) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.True;
    private static bool RequiredBool(JsonElement e, string key) =>
        e.TryGetProperty(key, out var v) && v.ValueKind is JsonValueKind.True or JsonValueKind.False
            ? v.GetBoolean() : throw InvalidMetadata();
    private static int? Number(JsonElement e, string key) =>
        e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out var n) ? n : null;
    private static int Count(JsonElement e, string key) =>
        e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.Array ? v.GetArrayLength() : 0;
    private static JsonElement[] Array(JsonElement e, string key) =>
        e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.Array
            ? v.EnumerateArray().ToArray() : throw InvalidMetadata();
    private static RequestFailureException InvalidMetadata() => new(503, "Jira metadata is unavailable, incomplete or invalid.");
}
