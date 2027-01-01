using System.Net;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.AspNetCore.DataProtection;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.Jira;
using SynTrace.Domain.Enums;
using SynTrace.Domain.Interfaces;
using SynTrace.Infrastructure.Integrations.Jira;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Repositories;
using SynTrace.Infrastructure.Services.Assistant;
using SynTrace.Infrastructure.Services.Meetings;

// Only the two external HTTP services are fixtures. The API, permissions,
// payload generation, EF ledger, retries, and mapping run in the real application.
internal sealed class LabPublication(string project, string company)
{
    private bool reviewed, approved, completed;
    private int writes;
    private readonly object sync = new();
    private string Source = "fixture-review";

    // In the Android run the review boundary is usable only for the source
    // produced by the real finalizer for the single captured segment.
    public void BindSource(string source)
    {
        lock (sync)
        {
            if (!source.StartsWith("live-room-", StringComparison.Ordinal) ||
                (Source != "fixture-review" && Source != source))
                throw new InvalidOperationException("Unexpected analysis source");
            Source = source;
        }
    }
    private string ItemId => company + ":source:" + Source + ":item:inventory";
    private string DraftId => ItemId + ":draft";
    private sealed record Review(string Title, string Evidence, int Line, string Description,
        string Acceptance, string Question);

    private static Review ReadReview()
    {
        var input = Environment.GetEnvironmentVariable("LAB_REVIEW");
        if (input is null) return new("Email inventory reports automatically",
            "The backend must automatically email inventory reports.", 2,
            "The backend must send inventory reports by email. Confirm recipients and schedule with the client before implementation.",
            "An inventory report can be delivered to confirmed recipients on the agreed schedule.", "");
        var item = JsonSerializer.Deserialize<Review>(Convert.FromBase64String(input), JsonSerializerOptions.Web)
            ?? throw new InvalidOperationException("Missing selected review");
        if (item.Line < 1 || !item.Evidence.Contains("inventory report", StringComparison.OrdinalIgnoreCase) ||
            string.IsNullOrWhiteSpace(item.Question) || !item.Description.EndsWith(item.Question, StringComparison.Ordinal))
            throw new InvalidOperationException("Invalid selected review");
        Console.WriteLine("LAB selected clarification from sealed meeting line " + item.Line);
        return item;
    }

    private readonly Review review = ReadReview();
    private string Title => review.Title;
    private string Description => review.Description;
    private string Acceptance => review.Acceptance;
    private string Evidence => review.Evidence;

    public void Configure(IServiceCollection services)
    {
        services.AddScoped<IMeetingGateway, MeetingGateway>();
        services.AddScoped<IMeetingDraftPublisher, MeetingDraftPublisher>();
        services.AddScoped<IJiraOAuthConnectionRepository, JiraOAuthConnectionRepository>();
        services.AddScoped<JiraApiClient>();
        services.AddScoped<JiraPreviewMetadataService>();
        services.Configure<MeetingPublicationOptions>(o => {
            o.EnableJiraDispatch = true;
            o.AllowedJiraProjectKeys = "LAB";
        });
        foreach (var name in new[] { "", "SynTrace.JiraMutation", AssistantClient.HttpClientName })
            services.AddHttpClient(name).ConfigurePrimaryHttpMessageHandler(() => new Boundary(this));
    }

    public static void Seed(IServiceProvider services, SynTraceDbContext db, Project local, string employee)
    {
        var protector = services.GetRequiredService<IDataProtectionProvider>()
            .CreateProtector("SynTrace.Integrations.Jira.Tokens.v1");
        local.JiraProject = new JiraProject { CompanyId = local.CompanyId, ExternalId = "123", Key = "LAB", Name = "Demo" };
        db.Add(new JiraConnection {
            Id = Guid.NewGuid().ToString(), CompanyId = local.CompanyId, ConnectedByEmployeeId = employee,
            JiraAccountId = "fixture", CloudId = "isolated", SiteUrl = "https://fixture.invalid",
            JiraConnectionType = JiraConnectionType.Company, LastSyncedAt = DateTime.UtcNow,
            CreatedAt = DateTime.UtcNow, UpdatedAt = DateTime.UtcNow, status = true,
            EncryptedAccessToken = protector.Protect(Guid.NewGuid().ToString("N"))
        });
    }

    private object Meeting(string correlationId) => new {
        correlationId, meetingDate = DateTime.UtcNow.ToString("yyyy-MM-dd"), unresolvedReferences = Array.Empty<string>(),
        rejectedItems = 0, runInfo = new { }, scope = new { agreed = new[] { ItemId },
            outOfScope = Array.Empty<string>(), open = Array.Empty<string>() },
        sourceId = Source, projectKey = project, title = "Inventory automation review",
        status = reviewed ? "approved" : "pending_review", sourceType = "online",
        summary = "Review payment retries, report delivery, access policies and deployment risks.",
        items = new[] { new { id = ItemId, jiraLinks = Array.Empty<string>(),
            suggestedLinks = Array.Empty<string>(), relatedKeys = Array.Empty<string>(),
            acceptanceSaid = Array.Empty<string>(), acceptanceSuggested = Array.Empty<string>(), type = "requirement", text = review.Question.Length == 0 ? Evidence : Title, evidence = Evidence,
            evidenceLines = new[]{Source == "fixture-review" ? review.Line : 1}, status = reviewed ? "approved" : "pending", needsReview = false,
            drafts = new[] { new { id = DraftId, title = Title, description = Description, acceptance = new[] {Acceptance},
                subtasks = Array.Empty<object>(), status = completed ? "published" : approved ? "approved" : "pending", stale = false,
                revision = approved ? 2 : 1, jiraLabel = "inventory-demo", jiraKey = completed ? "LAB-101" : null } }
        } }
    };

    private static HttpResponseMessage Ok(object value, HttpStatusCode code = HttpStatusCode.OK) =>
        new(code) { Content = JsonContent.Create(value) };

    private HttpResponseMessage Handle(HttpMethod method, Uri uri, JsonObject data, string correlationId)
    {
        if (uri.Host == "127.0.0.1" && uri.Port == 18000)
        {
            const string root = "/meetings/selected";
            var prefix = "/meetings/" + Source;
            var resource = Uri.UnescapeDataString(uri.AbsolutePath);
            if (resource != prefix && !resource.StartsWith(prefix + "/", StringComparison.Ordinal))
                return new(HttpStatusCode.NotFound);
            const string draft = root + "/drafts/current";
            var route = (root + resource[prefix.Length..]).Replace(root + "/drafts/" + DraftId, draft);
            switch (route)
            {
                case root when method == HttpMethod.Get:
                    return Ok(Meeting(correlationId));
                case root + "/document" when method == HttpMethod.Get:
                    return Ok(new { correlationId, status = reviewed ? "approved" : "pending_review", text = Evidence, projectKey = project, sourceId = Source });
                case root + "/review" when method == HttpMethod.Post && !reviewed &&
                    data["delete"]?.ToJsonString() == "[]":
                    // Flutter can approve the parent and its child in the same submission.
                    var selected = data["approve"]!.AsArray().Select(x => x!.ToString()).ToArray();
                    if (!selected.Contains(ItemId) || selected.Any(id => id != ItemId && id != DraftId))
                        return new(HttpStatusCode.BadRequest);
                    approved = selected.Contains(DraftId);
                    reviewed = true;
                    return Ok(Meeting(correlationId));
                case draft + "/review" when method == HttpMethod.Post && reviewed && !approved &&
                    data["action"]?.ToString() == "approve" && data["expectedRevision"]?.ToString() == "1":
                    approved = true;
                    return Ok(Meeting(correlationId));
                case draft + "/publication-reservation" when method == HttpMethod.Put && approved &&
                    (data["expectedDraft"]?["title"]?.ToString() == Title):
                    data["state"] = "reserved";
                    break;
                case draft + "/publication-completion" when method == HttpMethod.Put && writes == 1 &&
                    (data["issues"]?[0]?["issueKey"]?.ToString() == "LAB-101"):
                    completed = true;
                    data["state"] = "completed";
                    Console.WriteLine("LAB publication acknowledged once");
                    break;
                default: return new(HttpStatusCode.BadRequest);
            }
            data["sourceId"] = Source;
            data["draftId"] = DraftId;
            return Ok(data);
        }
        const string path = "/ex/jira/isolated/rest/api/3/";
        if (uri.Host != "api.atlassian.com") throw new InvalidOperationException();
        if (method == HttpMethod.Post && uri.AbsolutePath == path + "issue")
        {
            var fields = data["fields"]!;
            var body = fields["description"]!.ToJsonString();
            if (++writes != 1 || !approved || fields["project"]?["id"]?.ToString() != "123" ||
                fields["issuetype"]?["id"]?.ToString() != "7" || fields["summary"]?.ToString() != Title ||
                !body.Contains(JsonSerializer.Serialize(Description)[1..^1]) || !body.Contains(JsonSerializer.Serialize(Acceptance)[1..^1]) || fields["assignee"] != null)
                throw new InvalidOperationException("Unexpected publication");
            Console.WriteLine("LAB approved draft " + JsonSerializer.Serialize(new {
                issueType = "Task", summary = Title, description = Description, acceptance = new[] { Acceptance }
            }));
            return Ok(new { id = "101", key = "LAB-101" }, HttpStatusCode.Created);
        }
        if (method != HttpMethod.Get) return new(HttpStatusCode.BadRequest);
        var granted = new { havePermission = true };
        return uri.AbsolutePath switch {
            path + "myself" => Ok(new { accountId = "fixture" }),
            path + "project/123" => Ok(new { id = "123", key = "LAB" }),
            path + "mypermissions" => Ok(new { permissions = new Dictionary<string, object> { ["CREATE_ISSUES"] = granted, ["BROWSE_PROJECTS"] = granted } }),
            path + "issue/createmeta/123/issuetypes" => Ok(new { startAt = 0, total = 1,
                issueTypes = new[] { new { id = "7", name = "Task", subtask = false, hierarchyLevel = 0 } } }),
            path + "issue/createmeta/123/issuetypes/7" => Ok(new { startAt = 0, total = 3,
                fields = new[] { "summary", "description", "labels" }.Select(fieldId => new {
                    fieldId, name = fieldId, required = fieldId == "summary", operations = new[] { "set" } }) }),
            _ => new(HttpStatusCode.BadRequest)
        };
    }

    // No inner handler or network fallback, including on unexpected routes.
    private sealed class Boundary(LabPublication lab) : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            var data = request.Content is null ? new JsonObject() :
                JsonNode.Parse(await request.Content.ReadAsStringAsync(ct))!.AsObject();
            var correlation = request.Headers.TryGetValues("X-Correlation-Id", out var values) ? values.Single() : "";
            lock (lab.sync) return lab.Handle(request.Method, request.RequestUri!, data, correlation);
        }
    }
}
