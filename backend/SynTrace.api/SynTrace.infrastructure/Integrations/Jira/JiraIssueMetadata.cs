using System.Globalization;
using System.Text.Json;
using SynTrace.Domain.Entities;

namespace SynTrace.Infrastructure.Integrations.Jira;

/// <summary>
/// Shared REST/webhook projection. Missing or malformed fields preserve the last known value;
/// explicit null clears it. No network requests or cross-tenant field-ID assumptions.
/// </summary>
internal static class JiraIssueMetadata
{
    public static string[] DiscoverSprintFields(JsonElement catalog)
    {
        if (catalog.ValueKind != JsonValueKind.Array)
            throw new JsonException("Invalid Jira field catalog.");

        return catalog.EnumerateArray()
            .Where(f => f.Obj("schema")?.Str("custom")?.EndsWith(":gh-sprint",
                StringComparison.OrdinalIgnoreCase) == true)
            .Select(f => f.Str("id")).OfType<string>()
            .Where(IsCustomFieldId).Distinct(StringComparer.Ordinal)
            .OrderBy(id => id, StringComparer.Ordinal).ToArray();
    }

    public static string[] ReadSprintFields(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return [];
        try
        {
            return (JsonSerializer.Deserialize<string[]>(json) ?? [])
                .Where(IsCustomFieldId).Distinct(StringComparer.Ordinal).ToArray();
        }
        catch (JsonException) { return []; }
    }

    private static bool IsCustomFieldId(string? id) =>
        id is not null && id.StartsWith("customfield_", StringComparison.Ordinal) &&
        id.Length is > 12 and <= 64 && id.Skip(12).All(char.IsAsciiDigit);

    public static void Apply(JiraIssue issue, JsonElement? fields, IReadOnlyList<string> sprintFields,
        JsonElement? changelog = null)
    {
        if (Property(fields, "description", out var description))
        {
            if (description.ValueKind == JsonValueKind.Null)
                issue.Description = null;
            else if (description.ValueKind == JsonValueKind.String ||
                     (description.ValueKind == JsonValueKind.Object && description.Str("type") == "doc"))
                issue.Description = JiraJson.AdfToText(description);
        }

        // Jira's category key is independent of localized/custom status names.
        // If a status is provided without its category, mark the category unknown.
        if (Property(fields, "status", out var status))
        {
            var category = status.Obj("statusCategory")?.Str("key")?.ToLowerInvariant();
            issue.StatusCategory = category is "new" or "indeterminate" or "done" ? category : null;
        }
        else if (FindChange(changelog, "status", "Status") is not null)
            issue.StatusCategory = null;

        ApplyNamed(fields, changelog, "issuetype", "Issue Type",
            id => issue.IssueTypeId = id, name => issue.IssueType = name);
        ApplyNamed(fields, changelog, "priority", "Priority",
            id => issue.PriorityId = id, name => issue.Priority = name);

        if (Property(fields, "duedate", out var due))
            ApplyDueDate(issue, due);
        else if (FindChange(changelog, "duedate", "Due Date") is { } dueChange &&
                 dueChange.TryGetProperty("to", out var dueTo))
        {
            if (dueTo.ValueKind == JsonValueKind.Null &&
                !string.IsNullOrWhiteSpace(dueChange.Str("toString")))
            {
                if (dueChange.TryGetProperty("toString", out var dueText))
                    ApplyDueDate(issue, dueText);
            }
            else
                ApplyDueDate(issue, dueTo);
        }

        ApplyParent(issue, fields, changelog);
        ApplySprints(issue, fields, sprintFields, changelog);
    }

    private static void ApplyParent(JiraIssue issue, JsonElement? fields, JsonElement? changelog)
    {
        if (Property(fields, "parent", out var parent))
        {
            if (parent.ValueKind == JsonValueKind.Null)
            {
                issue.ParentKnown = true;
                issue.ParentExternalId = null;
            }
            else if (parent.ValueKind == JsonValueKind.Object && ValidParent(parent.Str("id")) is { } id &&
                     !string.Equals(id, issue.ExternalId, StringComparison.Ordinal))
            {
                issue.ParentKnown = true;
                issue.ParentExternalId = id;
            }
            else
            {
                issue.ParentKnown = false;
                issue.ParentExternalId = null;
            }
            return;
        }

        // Do not guess hierarchy from legacy Epic Link names or arbitrary issue links.
        if (FindChange(changelog, "parent", "Parent") is not { } change) return;
        if (change.TryGetProperty("to", out var to) && to.ValueKind == JsonValueKind.Null &&
            string.IsNullOrWhiteSpace(change.Str("toString")))
        {
            issue.ParentKnown = true;
            issue.ParentExternalId = null;
        }
        else if (ValidParent(change.Str("to")) is { } next &&
                 !string.Equals(next, issue.ExternalId, StringComparison.Ordinal))
        {
            issue.ParentKnown = true;
            issue.ParentExternalId = next;
        }
        else
        {
            issue.ParentKnown = false;
            issue.ParentExternalId = null;
        }
    }

    private static string? ValidParent(string? id) =>
        id is { Length: > 0 and <= 64 } && id.All(char.IsAsciiDigit) ? id : null;

    private static bool Property(JsonElement? obj, string name, out JsonElement value)
    {
        value = default;
        return obj is { ValueKind: JsonValueKind.Object } element &&
            element.TryGetProperty(name, out value);
    }

    private static JsonElement? FindChange(JsonElement? changelog, string id, string? label)
    {
        if (changelog?.Arr("items") is not { } items) return null;
        JsonElement? found = null;
        foreach (var item in items.EnumerateArray())
        {
            // If Jira supplies the stable field ID it takes precedence over display names.
            if (string.Equals(item.Str("fieldId"), id, StringComparison.OrdinalIgnoreCase) ||
                (item.Str("fieldId") is null && label is not null &&
                 string.Equals(item.Str("field"), label, StringComparison.OrdinalIgnoreCase)))
                found = item;
        }
        return found;
    }

    private static void ApplyNamed(JsonElement? fields, JsonElement? changelog, string field,
        string label, Action<string?> setId, Action<string?> setName)
    {
        if (Property(fields, field, out var value))
        {
            if (value.ValueKind == JsonValueKind.Null)
            {
                setId(null);
                setName(null);
            }
            else if (value.ValueKind == JsonValueKind.Object)
            {
                if (value.Str("id") is { Length: > 0 and <= 64 } id) setId(id);
                if (value.Str("name") is { Length: > 0 and <= 256 } name) setName(name);
            }
            return;
        }

        // Some webhook payloads are partial but include the field change itself.
        // Do not infer a clear from a missing field or from an absent changelog value.
        if (FindChange(changelog, field, label) is not { } change ||
            !change.TryGetProperty("to", out var to))
            return;

        var nextId = change.Str("to");
        var nextName = change.Str("toString");
        if (to.ValueKind == JsonValueKind.Null && string.IsNullOrEmpty(nextName))
        {
            setId(null);
            setName(null);
            return;
        }
        if (nextId is { Length: > 0 and <= 64 }) setId(nextId);
        if (nextName is { Length: > 0 and <= 256 }) setName(nextName);
    }

    private static void ApplyDueDate(JiraIssue issue, JsonElement value)
    {
        if (value.ValueKind == JsonValueKind.Null)
            issue.DueDate = null;
        else if (value.ValueKind == JsonValueKind.String &&
                 DateOnly.TryParseExact(value.GetString(), "yyyy-MM-dd", CultureInfo.InvariantCulture,
                     DateTimeStyles.None, out var date))
            issue.DueDate = date;
    }

    private static void ApplySprints(JiraIssue issue, JsonElement? fields, IReadOnlyList<string> sprintFields,
        JsonElement? changelog)
    {
        if (sprintFields.Count == 0) return; // catalog not yet available or Jira Software not enabled

        var ids = new HashSet<string>(StringComparer.Ordinal);
        foreach (var field in sprintFields)
        {
            if (Property(fields, field, out var value))
            {
                if (!TryReadSprintValue(value, ids)) return;
            }
            else if (sprintFields.Count == 1 &&
                     FindChange(changelog, field, null) is { } change &&
                     change.TryGetProperty("to", out var to))
            {
                // Changelog IDs are authoritative, not the sprint names in toString.
                if (to.ValueKind == JsonValueKind.Null && !string.IsNullOrWhiteSpace(change.Str("toString")))
                    return;
                if (!TryReadSprintValue(to, ids)) return;
            }
            else
                return; // never replace an aggregate with a partial/missing snapshot
        }

        issue.SprintIdsJson = JsonSerializer.Serialize(ids.OrderBy(id => id, StringComparer.Ordinal).ToArray());
    }

    private static bool TryReadSprintValue(JsonElement value, HashSet<string> ids)
    {
        if (value.ValueKind == JsonValueKind.Null) return true;
        if (value.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in value.EnumerateArray())
                if (!TryReadSprintValue(item, ids)) return false;
            return true;
        }

        if (value.ValueKind == JsonValueKind.Object)
            return AddSprintId(value.Str("id"), ids);
        if (value.ValueKind == JsonValueKind.Number)
            return AddSprintId(value.GetRawText(), ids);
        if (value.ValueKind != JsonValueKind.String) return false;

        var text = value.GetString();
        if (string.IsNullOrWhiteSpace(text)) return true;
        // Jira's sprint changelog may contain a comma-separated list of external IDs.
        foreach (var id in text.Split(',', StringSplitOptions.TrimEntries))
            if (!AddSprintId(id, ids)) return false;
        return true;
    }

    private static bool AddSprintId(string? value, HashSet<string> ids)
    {
        if (!long.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out var id) || id <= 0)
            return false;
        ids.Add(id.ToString(CultureInfo.InvariantCulture));
        return true;
    }
}
