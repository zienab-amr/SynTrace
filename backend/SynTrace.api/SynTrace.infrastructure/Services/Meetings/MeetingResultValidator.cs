using System.Text.Json;
using SynTrace.Application.Exceptions;

namespace SynTrace.Infrastructure.Services.Meetings;

// Structural validation at the .NET trust boundary. Do not silently repair a
// malformed AI response, advance a cursor, or authorize publication from it.
// Semantic evidence verification still belongs to the extraction pipeline.
internal static class MeetingResultValidator
{
    internal static RequestFailureException Invalid() => new(503, "Invalid meeting result from AI service. Reload the meeting before retrying.");

    internal static void Gateway(HttpMethod method, string path, byte[] bytes, string correlation,
        string companyId, string? expectedSourceId, string? expectedProject)
    {
        try
        {
            using var document = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 48 });
            var root = document.RootElement;
            Object(root);
            UniqueProperties(root);
            // Publication protocol has its own strict identity/fingerprint
            // checks; not every acknowledgement includes a correlationId.
            var parts = path.Split('?')[0].Split('/', StringSplitOptions.RemoveEmptyEntries)
                .Select(Uri.UnescapeDataString).ToArray();
            if (parts.Length == 4 && parts[0] == "meetings" &&
                parts[2] == "drafts" && parts[3] is "publication-reservation" or "publication-completion")
                return;
            if (parts.Length == 5 && parts[0] == "meetings" && parts[2] == "drafts" &&
                parts[4] is "publication-reservation" or "publication-completion") return;

            if (String(root, "correlationId", 200) != correlation) throw Invalid();
            if (parts.Length == 0) throw Invalid();
            if (parts[0] == "meetings")
            {
                if (parts.Length == 3 && parts[2] == "document" && method == HttpMethod.Get)
                {
                    State(root);
                    Text(root, "text", 2_000_000, allowEmpty: true);
                    OptionalText(root, "editedBy", 1024);
                    OptionalText(root, "editedAt", 200);
                }
                else if (parts.Length == 4 && parts[2] == "document" && parts[3] == "rewrite")
                {
                    Text(root, "proposal", 2_000_000);
                    OptionalText(root, "part", 40_000);
                    TextArray(root, "warnings", 2000, 2000);
                }
                else Source(root, companyId, expectedSourceId ?? (parts.Length > 1 ? parts[1] : null), expectedProject);
            }
            else if (parts[0] == "live-sessions" && parts.Length >= 2)
            {
                if (parts.Length == 2) LiveView(root, parts[1], expectedProject);
                else if (parts[2] == "end") End(root, parts[1]);
                else LiveSuggestions(root, null);
            }
            else if (parts[0] == "projects" && parts.Length == 3)
            {
                if (parts[2] == "meetings")
                {
                    var ids = new HashSet<string>(StringComparer.Ordinal);
                    foreach (var meeting in Array(root, "meetings", 10000).EnumerateArray())
                    {
                        Object(meeting);
                        if (!ids.Add(String(meeting, "sourceId", 200)) ||
                            !string.Equals(String(meeting, "projectKey", 450), parts[1], StringComparison.OrdinalIgnoreCase))
                            throw Invalid();
                        State(meeting);
                        Count(meeting, "items");
                        Count(meeting, "toReview");
                    }
                }
                else if (parts[2] == "requirements") Requirements(root, parts[1], null);
                else if (parts[2] == "open-questions") Questions(root, "openQuestions");
            }
            else if (parts[0] == "requirements" && parts.Length == 2)
                Requirements(root, null, parts[1]);
        }
        catch (JsonException) { throw Invalid(); }
    }

    internal static void Source(JsonElement root, string companyId, string? expectedId, string? expectedProject)
    {
        Object(root);
        UniqueProperties(root);
        var id = String(root, "sourceId", 200);
        var project = String(root, "projectKey", 450);
        if (expectedId is not null && id != expectedId ||
            expectedProject is not null && !string.Equals(project, expectedProject, StringComparison.OrdinalIgnoreCase))
            throw Invalid();
        if (String(root, "sourceType", 32) is not ("online" or "offline" or "note" or "pdf")) throw Invalid();
        var status = State(root);
        OptionalText(root, "title", 1000);
        String(root, "meetingDate", 40);
        OptionalText(root, "summary", 2_000_000);
        OptionalText(root, "notes", 2_000_000);
        TextArray(root, "unresolvedReferences", 20000, 200);
        Count(root, "rejectedItems");
        Object(Required(root, "runInfo"));
        var items = new HashSet<string>(StringComparer.Ordinal);
        var drafts = new HashSet<string>(StringComparer.Ordinal);
        var prefix = companyId + ":source:" + id + ":item:";
        foreach (var item in Array(root, "items", 20000).EnumerateArray())
        {
            Object(item);
            var itemId = String(item, "id", 1024);
            if (!itemId.StartsWith(prefix, StringComparison.Ordinal) || !items.Add(itemId)) throw Invalid();
            if (String(item, "type", 40) is not ("requirement" or "decision" or "action_item" or "blocker" or "open_question"))
                throw Invalid();
            Text(item, "text", 10000);
            OptionalText(item, "evidence", 100000);
            Lines(item, "evidenceLines", null);
            OptionalText(item, "owner", 1000);
            OptionalText(item, "due", 1000);
            Boolean(item, "needsReview");
            var itemStatus = String(item, "status", 32);
            if (itemStatus is not ("pending" or "approved") || status == "approved" && itemStatus != "approved") throw Invalid();
            JiraLinks(item, "jiraLinks");
            JiraLinks(item, "suggestedLinks");
            TextArray(item, "relatedKeys", 20000, 200);
            TextArray(item, "acceptanceSaid", 20000, 10000);
            TextArray(item, "acceptanceSuggested", 20000, 10000);
            foreach (var draft in Array(item, "drafts", 1000).EnumerateArray())
            {
                Object(draft);
                var draftId = String(draft, "id", 1024);
                if (draftId != itemId + ":draft" || !drafts.Add(draftId)) throw Invalid();
                Text(draft, "title", 10000);
                OptionalText(draft, "description", 100000);
                TextArray(draft, "acceptance", 1000, 10000);
                Count(draft, "revision");
                Boolean(draft, "stale");
                if (String(draft, "status", 32) is not ("pending" or "approved" or "published")) throw Invalid();
                foreach (var subtask in Array(draft, "subtasks", 1000).EnumerateArray())
                {
                    Object(subtask);
                    Text(subtask, "title", 10000);
                    OptionalText(subtask, "tag", 1000);
                    OptionalText(subtask, "assignee", 1000);
                }
                var jiraKey = OptionalText(draft, "jiraKey", 200);
                if (!string.IsNullOrEmpty(jiraKey) && !ValidJiraKey(jiraKey)) throw Invalid();
            }
        }
        var scope = Required(root, "scope");
        Object(scope);
        foreach (var group in new[] { "agreed", "outOfScope", "open" })
            foreach (var value in Array(scope, group, 20000).EnumerateArray())
                if (value.ValueKind != JsonValueKind.String || !items.Contains(value.GetString()!)) throw Invalid();
    }

    internal static void LiveView(JsonElement root, string sessionId, string? project)
    {
        Object(root);
        if (String(root, "sessionId", 200) != sessionId ||
            project is not null && !string.Equals(String(root, "projectKey", 450), project, StringComparison.OrdinalIgnoreCase))
            throw Invalid();
        String(root, "projectKey", 450);
        if (String(root, "status", 32) is not ("live" or "ended")) throw Invalid();
        // paged-v1 may expose its cursor under processedThroughSequence.
        if (root.TryGetProperty("linesSeen", out _)) Count(root, "linesSeen");
        else Count(root, "processedThroughSequence");
        LiveSuggestions(root, null);
    }

    internal static void LiveSuggestions(JsonElement root, long? through)
    {
        Object(root);
        UniqueProperties(root);
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var item in Array(root, "suggestions", 10000).EnumerateArray())
        {
            Object(item);
            if (!seen.Add(String(item, "id", 200)) ||
                String(item, "kind", 40) is not ("ask_client" or "missing" or "conflict" or "reminder" or "risk" or "unverified"))
                throw Invalid();
            Text(item, "text", 10000);
            OptionalText(item, "quote", 100000);
            Lines(item, "lines", through);
            Boolean(item, "done");
            if (item.TryGetProperty("ref", out var reference) && reference.ValueKind != JsonValueKind.Null)
            {
                Object(reference);
                String(reference, "type", 100);
                String(reference, "id", 1024);
                Text(reference, "text", 100000);
                OptionalText(reference, "where", 100000);
            }
        }
        if (root.TryGetProperty("answer", out var answer) && answer.ValueKind != JsonValueKind.Null)
        {
            Object(answer);
            Text(answer, "text", 100000);
            OptionalText(answer, "quote", 100000);
            Lines(answer, "lines", through);
        }
        if (root.TryGetProperty("linesSeen", out _)) Count(root, "linesSeen");
    }

    private static void End(JsonElement root, string session)
    {
        if (String(root, "sessionId", 200) != session || String(root, "status", 32) != "ended") throw Invalid();
        var source = OptionalText(root, "sourceId", 200);
        if (source is not null && source != "live-" + session) throw Invalid();
        var next = Required(root, "nextMeeting");
        Object(next);
        Questions(next, "openQuestions");
        foreach (var item in Array(next, "notAsked", 10000).EnumerateArray())
        {
            Object(item);
            Text(item, "text", 10000);
            String(item, "kind", 40);
            OptionalText(item, "quote", 100000);
        }
    }

    private static void Requirements(JsonElement root, string? project, string? id)
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var item in Array(root, "requirements", 20000).EnumerateArray())
        {
            Object(item);
            var actual = String(item, "id", 1024);
            if (!seen.Add(actual) || id is not null && id != actual ||
                project is not null && !string.Equals(String(item, "projectKey", 450), project, StringComparison.OrdinalIgnoreCase))
                throw Invalid();
            String(item, "projectKey", 450);
            Text(item, "text", 10000);
            String(item, "status", 40);
            foreach (var change in Array(item, "changes", 20000).EnumerateArray())
            {
                Object(change);
                String(change, "type", 100);
                Lines(change, "lines", null);
                OptionalText(change, "quote", 100000);
            }
        }
        if (id is not null && seen.Count != 1) throw Invalid();
    }

    private static void Questions(JsonElement root, string name)
    {
        foreach (var question in Array(root, name, 20000).EnumerateArray())
        {
            Object(question);
            String(question, "id", 1024);
            Text(question, "text", 10000);
            OptionalText(question, "quote", 100000);
        }
    }

    private static void JiraLinks(JsonElement item, string name)
    {
        foreach (var link in Array(item, name, 20000).EnumerateArray())
        {
            Object(link);
            if (!ValidJiraKey(String(link, "key", 200))) throw Invalid();
            var url = OptionalText(link, "url", 4096);
            if (!string.IsNullOrEmpty(url) &&
                (!Uri.TryCreate(url, UriKind.Absolute, out var uri) ||
                 uri.Scheme is not ("http" or "https") || !string.IsNullOrEmpty(uri.UserInfo)))
                throw Invalid();
            if (link.TryGetProperty("score", out var score) && score.ValueKind != JsonValueKind.Null &&
                (score.ValueKind != JsonValueKind.Number || !score.TryGetDouble(out var value) || !double.IsFinite(value)))
                throw Invalid();
        }
    }

    private static bool ValidJiraKey(string key)
    {
        var dash = key.LastIndexOf('-');
        return dash > 0 && dash < key.Length - 1 &&
            key[..dash].All(c => char.IsAsciiLetterOrDigit(c) || c == '_') &&
            key[(dash + 1)..].All(char.IsAsciiDigit);
    }

    private static string State(JsonElement root)
    {
        var value = String(root, "status", 32);
        return value is "processing" or "pending_review" or "approved" or "failed" ? value : throw Invalid();
    }

    private static void UniqueProperties(JsonElement node)
    {
        if (node.ValueKind == JsonValueKind.Object)
        {
            var keys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var property in node.EnumerateObject())
            {
                if (!keys.Add(property.Name)) throw Invalid();
                UniqueProperties(property.Value);
            }
        }
        else if (node.ValueKind == JsonValueKind.Array)
            foreach (var item in node.EnumerateArray()) UniqueProperties(item);
    }

    private static void Object(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Object) throw Invalid();
    }

    private static JsonElement Required(JsonElement root, string name) =>
        root.ValueKind == JsonValueKind.Object && root.TryGetProperty(name, out var value) ? value : throw Invalid();

    private static JsonElement Array(JsonElement root, string name, int max)
    {
        var value = Required(root, name);
        return value.ValueKind == JsonValueKind.Array && value.GetArrayLength() <= max ? value : throw Invalid();
    }

    private static string String(JsonElement root, string name, int max) => Text(root, name, max);

    private static string Text(JsonElement root, string name, int max, bool allowEmpty = false)
    {
        var value = Required(root, name);
        if (value.ValueKind != JsonValueKind.String) throw Invalid();
        var text = value.GetString()!;
        return text.Length <= max && (allowEmpty || !string.IsNullOrWhiteSpace(text)) ? text : throw Invalid();
    }

    private static string? OptionalText(JsonElement root, string name, int max)
    {
        if (!root.TryGetProperty(name, out var value) || value.ValueKind == JsonValueKind.Null) return null;
        return Text(root, name, max, true);
    }

    private static void TextArray(JsonElement root, string name, int max, int length)
    {
        foreach (var value in Array(root, name, max).EnumerateArray())
            if (value.ValueKind != JsonValueKind.String || value.GetString()!.Length > length) throw Invalid();
    }

    private static void Boolean(JsonElement root, string name)
    {
        if (Required(root, name).ValueKind is not (JsonValueKind.True or JsonValueKind.False)) throw Invalid();
    }

    private static void Count(JsonElement root, string name)
    {
        var value = Required(root, name);
        if (value.ValueKind != JsonValueKind.Number || !value.TryGetInt64(out var count) || count < 0) throw Invalid();
    }

    private static void Lines(JsonElement root, string name, long? through)
    {
        foreach (var value in Array(root, name, 200000).EnumerateArray())
            if (value.ValueKind != JsonValueKind.Number || !value.TryGetInt64(out var line) ||
                line < 1 || through is long max && line > max) throw Invalid();
    }
}
