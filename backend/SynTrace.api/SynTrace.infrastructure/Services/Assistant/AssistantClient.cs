using System.Text.Json;
using System.Net;
using System.Net.Http.Json;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts.Assistant;
using SynTrace.Infrastructure.Options;

namespace SynTrace.Infrastructure.Services.Assistant;

/// <summary>Calls the AI service. Question and answer text must never be logged.</summary>
public sealed class AssistantClient : IAssistantClient
{
    public const string HttpClientName = "SynTrace.Assistant";
    // Limit buffered JSON, including error responses. Keep the existing SSE
    // line/answer/event limits; enforce the line limit before allocating it.
    private const int MaxBufferedResponseBytes = 8 * 1024 * 1024;
    private const int MaxStreamingLineChars = 1_000_000;
    private readonly IHttpClientFactory _httpClientFactory;
    private readonly AiServiceOptions _options;
    private readonly ILogger<AssistantClient> _logger;
    private readonly AssistantTraceabilityGrant? _traceabilityGrant;

    public AssistantClient(
        IHttpClientFactory httpClientFactory,
        IOptions<AiServiceOptions> options,
        ILogger<AssistantClient> logger, AssistantTraceabilityGrant? traceabilityGrant = null)
    {
        _httpClientFactory = httpClientFactory;
        _options = options.Value;
        _logger = logger;
        _traceabilityGrant = traceabilityGrant;
    }

    public async Task<AssistantResult> AskAsync(
        string question,
        string companyId,
        string employeeId,
        AssistantProjectScope scope,
        string correlationId,
        string? jiraAccountId,
        string conversationId,
        IReadOnlyList<AssistantHistoryTurn> history,
        IReadOnlyList<string> addedTo,
        IReadOnlyList<string> quotedExcerpts,
        bool clearAiMemory,
        CancellationToken cancellationToken,
        string? transcript = null,
        string? meetingDate = null,
        Func<string, CancellationToken, Task>? onDelta = null)
    {
        if (string.IsNullOrWhiteSpace(_options.BaseUrl) || string.IsNullOrWhiteSpace(_options.ApiKey))
        {
            _logger.LogError("AiService:BaseUrl or AiService:ApiKey is not set.");
            return new(null, AssistantFailure.Misconfigured);
        }

        if (scope.FeatureAuthorization is not { ContractVersion: 1 } authorization ||
            string.IsNullOrWhiteSpace(authorization.AuthorizationRevision) ||
            !authorization.EffectivePermissions.Contains(
                SynTrace.Application.Contracts.Authorization.PermissionKeys.Assistant.Use, StringComparer.Ordinal) ||
            !authorization.EffectivePermissions.Contains(
                SynTrace.Application.Contracts.Authorization.PermissionKeys.Projects.Read, StringComparer.Ordinal))
        {
            // No backend caller may fall back to an unversioned or missing authorization context.
            _logger.LogWarning("Assistant authorization context is missing or invalid (correlation {CorrelationId}).",
                correlationId);
            return new(null, AssistantFailure.Misconfigured);
        }

        var payload = new Dictionary<string, object>
        {
            ["background"] = onDelta is null,
            ["question"] = question,
            ["companyId"] = companyId,
            ["employeeId"] = employeeId,
            ["employeeDisplayName"] = scope.EmployeeDisplayName!,
            ["allowedProjects"] = _options.EnableMeetingContract ? scope.MeetingProjectIds : scope.JiraKeys,
            ["jiraAccountId"] = jiraAccountId!,
            ["githubUserId"] = scope.GitHubUserId!,
            ["githubLogin"] = scope.GitHubLogin!,
            ["allowedGitHubBindingIds"] = scope.AllowedGitHubBindingIds,
            ["featureAuthorization"] = authorization,
            ["conversationId"] = conversationId,
            // The AI accepts question/answer pairs in chronological order.
            ["history"] = history.Select(turn => new { question = turn.Question, answer = turn.Answer }).ToArray(),
            ["addedTo"] = addedTo,
            // Selected excerpts are extra context, NOT completed chat turns.
            ["quotedExcerpts"] = quotedExcerpts
        };
        if ((_options.EnableSynTraceProjectScope || _options.EnableMeetingContract) &&
            _traceabilityGrant?.Issue(companyId, employeeId, authorization) is { } grant)
            payload["traceabilityGrant"] = grant;

        // When history is empty after an edit, AI's in-process memory must be cleared.
        // In the currently deployed AI implementation, [] falls back to process memory.
        if (clearAiMemory) payload["editedTurns"] = 50;
        // A transcript part pasted in the chat during a meeting: live help, under the meeting contract only.
        if (_options.EnableMeetingContract && !string.IsNullOrWhiteSpace(transcript))
        {
            payload["transcript"] = transcript;
            if (!string.IsNullOrWhiteSpace(meetingDate)) payload["meetingDate"] = meetingDate;
        }
        if (_options.EnableMeetingContract)
            payload["permissions"] = scope.MeetingPermissions ??
                new SynTrace.Application.Contracts.Meetings.MeetingAssistantPermissions(false, false, false, false);
        if (_options.EnableSynTraceProjectScope || _options.EnableMeetingContract)
            payload["allowedSynTraceProjectIds"] = scope.SynTraceProjectIds;

        if (onDelta is not null && !_options.EnableAssistantStreaming)
            return new(null, AssistantFailure.Misconfigured);
        var endpoint = onDelta is null ? "ask" : "ask/stream";
        using var request = new HttpRequestMessage(HttpMethod.Post, $"{_options.BaseUrl.TrimEnd('/')}/{endpoint}")
        {
            Content = JsonContent.Create(payload)
        };
        request.Headers.Add("X-Internal-Api-Key", _options.ApiKey);
        request.Headers.Add("X-Correlation-Id", correlationId);
        if (onDelta is not null)
            request.Headers.Accept.ParseAdd("text/event-stream");

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(_options.TimeoutSeconds, 1, 180)));

        try
        {
            var client = _httpClientFactory.CreateClient(HttpClientName);
            client.Timeout = Timeout.InfiniteTimeSpan;   // the linked token above is the only timeout
            client.MaxResponseContentBufferSize = MaxBufferedResponseBytes;
            using var response = await client.SendAsync(request, onDelta is null
                ? HttpCompletionOption.ResponseContentRead : HttpCompletionOption.ResponseHeadersRead, timeout.Token);

            if (onDelta is not null && response.StatusCode == HttpStatusCode.OK)
                return await ReadStreamingAnswerAsync(response, correlationId, onDelta, timeout.Token);
            if (onDelta is not null && response.StatusCode == HttpStatusCode.Accepted)
                return new(null, AssistantFailure.Unavailable);

            if (response.StatusCode is HttpStatusCode.OK or HttpStatusCode.Accepted)
                return await ReadAnswerAsync(response, correlationId, timeout.Token);

            _logger.LogWarning("AI service returned {Status} (correlation {CorrelationId}).",
                (int)response.StatusCode, correlationId);

            return response.StatusCode switch
            {
                HttpStatusCode.BadRequest or HttpStatusCode.UnprocessableEntity => new(null, AssistantFailure.BadRequest),
                HttpStatusCode.Unauthorized => new(null, AssistantFailure.Misconfigured),
                HttpStatusCode.Conflict => new(null, AssistantFailure.Cancelled),
                HttpStatusCode.TooManyRequests => new(null, AssistantFailure.RateLimited),
                HttpStatusCode.Forbidden => new(null, AssistantFailure.Forbidden),
                _ => new(null, AssistantFailure.Unavailable)
            };
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            _logger.LogWarning("AI service timed out (correlation {CorrelationId}).", correlationId);
            await CancelAsync(correlationId, CancellationToken.None);
            return new(null, AssistantFailure.Unavailable);
        }
        catch (JsonException)
        {
            _logger.LogWarning("AI service returned an invalid response (correlation {CorrelationId}).", correlationId);
            return new(null, AssistantFailure.Unavailable);
        }
        catch (IOException)
        {
            _logger.LogWarning("AI response stream ended unexpectedly (correlation {CorrelationId}).", correlationId);
            return new(null, AssistantFailure.Unavailable);
        }
        catch (HttpRequestException ex)
        {
            _logger.LogWarning("AI service is unreachable: {Error} (correlation {CorrelationId}).",
                ex.GetType().Name, correlationId);
            return new(null, AssistantFailure.Unavailable);
        }
    }

    // Internal SSE v1: one JSON data line per event, explicit correlation on
    // every event. No replay, synthetic chunks, or fallback to a full JSON response.
    private static async Task<AssistantResult> ReadStreamingAnswerAsync(HttpResponseMessage response,
        string correlationId, Func<string, CancellationToken, Task> onDelta, CancellationToken ct)
    {
        if (!string.Equals(response.Content.Headers.ContentType?.MediaType, "text/event-stream",
                StringComparison.OrdinalIgnoreCase))
            return new(null, AssistantFailure.Unavailable);

        await using var body = await response.Content.ReadAsStreamAsync(ct);
        using var reader = new StreamReader(body);
        var lines = new BoundedStreamingLines(reader);
        var collected = new System.Text.StringBuilder();
        var jsonOptions = new JsonSerializerOptions(JsonSerializerDefaults.Web);
        string? eventName = null, data = null;
        bool started = false;
        int events = 0;
        while (await lines.ReadAsync(ct) is { } line)
        {
            if (line.StartsWith(':')) continue; // heartbeat
            if (line.StartsWith("event:", StringComparison.Ordinal) && eventName is null)
                eventName = line[6..].Trim();
            else if (line.StartsWith("data:", StringComparison.Ordinal) && data is null)
                data = line[5..].TrimStart();
            else if (line.Length == 0)
            {
                if (eventName is null && data is null) continue;
                if (eventName is null || data is null || ++events > 100_000)
                    return new(null, AssistantFailure.Unavailable);
                using var json = JsonDocument.Parse(data);
                var value = json.RootElement;
                if (value.ValueKind != JsonValueKind.Object ||
                    !value.TryGetProperty("correlationId", out var id) ||
                    id.ValueKind != JsonValueKind.String || id.GetString() != correlationId)
                    return new(null, AssistantFailure.Unavailable);

                if (eventName == "started" && !started)
                    started = true;
                else if (eventName == "delta" && started &&
                    value.TryGetProperty("text", out var token) && token.ValueKind == JsonValueKind.String)
                {
                    var text = token.GetString()!;
                    if (text.Length == 0 || text.Length > 16_384 || collected.Length + text.Length > 500_000)
                        return new(null, AssistantFailure.Unavailable);
                    collected.Append(text);
                    await onDelta(text, ct);
                }
                else if (eventName == "completed" && started)
                {
                    var answer = value.Deserialize<AssistantAnswer>(jsonOptions);
                    if (answer is null || answer.Answer is null ||
                        !string.Equals(answer.Answer, collected.ToString(), StringComparison.Ordinal))
                        return new(null, AssistantFailure.Unavailable);
                    return new(answer, AssistantFailure.None);
                }
                else if (eventName == "cancelled")
                    return new(null, AssistantFailure.Cancelled);
                else if (eventName == "error")
                    return new(null, AssistantFailure.Unavailable);
                else
                    return new(null, AssistantFailure.Unavailable);
                eventName = data = null;
            }
            else
                return new(null, AssistantFailure.Unavailable);
        }
        return new(null, AssistantFailure.Unavailable); // truncated stream
    }

    // StreamReader.ReadLineAsync allocates the entire line before a length
    // check is possible. Read in bounded chunks and reject before appending
    // beyond the existing protocol limit. Preserve LF, CRLF and CR semantics.
    private sealed class BoundedStreamingLines(StreamReader reader)
    {
        private readonly char[] _buffer = new char[4096];
        private int _offset;
        private int _count;
        private bool _skipLf;

        public async Task<string?> ReadAsync(CancellationToken ct)
        {
            var line = new System.Text.StringBuilder();
            while (true)
            {
                ct.ThrowIfCancellationRequested();
                if (_offset == _count)
                {
                    _count = await reader.ReadAsync(_buffer.AsMemory(), ct);
                    _offset = 0;
                    if (_count == 0) return line.Length == 0 ? null : line.ToString();
                }
                if (_skipLf)
                {
                    _skipLf = false;
                    if (_buffer[_offset] == '\n')
                    {
                        _offset++;
                        continue;
                    }
                }

                var start = _offset;
                while (_offset < _count && _buffer[_offset] is not ('\r' or '\n'))
                    _offset++;
                var length = _offset - start;
                if (length > MaxStreamingLineChars - line.Length)
                    throw new JsonException("AI streaming line exceeds the supported limit.");
                line.Append(_buffer, start, length);

                if (_offset < _count)
                {
                    _skipLf = _buffer[_offset++] == '\r';
                    return line.ToString();
                }
            }
        }
    }

    private static async Task<AssistantResult> ReadAnswerAsync(HttpResponseMessage response,
        string correlationId, CancellationToken ct)
    {
        if (response.StatusCode == HttpStatusCode.Accepted)
        {
            var accepted = await response.Content.ReadFromJsonAsync<WorkingResponse>(ct);
            return accepted is { Status: "working" } &&
                string.Equals(accepted.CorrelationId, correlationId, StringComparison.Ordinal)
                ? new AssistantResult(null, AssistantFailure.None) { IsWorking = true }
                : new(null, AssistantFailure.Unavailable);
        }
        var answer = await response.Content.ReadFromJsonAsync<AssistantAnswer>(ct);
        return answer is not null && answer.Answer is not null &&
            string.Equals(answer.CorrelationId, correlationId, StringComparison.Ordinal)
            ? new(answer, AssistantFailure.None) : new(null, AssistantFailure.Unavailable);
    }

    private sealed record WorkingResponse(string Status, string CorrelationId);

    public async Task<AssistantResult> PollAsync(string correlationId, string companyId,
        string employeeId, CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(_options.BaseUrl) || string.IsNullOrWhiteSpace(_options.ApiKey))
            return new(null, AssistantFailure.Misconfigured);

        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(4));
        var url = $"{_options.BaseUrl.TrimEnd('/')}/ask/{Uri.EscapeDataString(correlationId)}" +
            $"?companyId={Uri.EscapeDataString(companyId)}&employeeId={Uri.EscapeDataString(employeeId)}";
        using var request = new HttpRequestMessage(HttpMethod.Get, url);
        request.Headers.Add("X-Internal-Api-Key", _options.ApiKey);
        request.Headers.Add("X-Correlation-Id", correlationId);
        try
        {
            var client = _httpClientFactory.CreateClient(HttpClientName);
            client.Timeout = Timeout.InfiniteTimeSpan;
            client.MaxResponseContentBufferSize = MaxBufferedResponseBytes;
            using var response = await client.SendAsync(request, timeout.Token);
            if (response.StatusCode is HttpStatusCode.OK or HttpStatusCode.Accepted)
                return await ReadAnswerAsync(response, correlationId, timeout.Token);
            return response.StatusCode switch
            {
                HttpStatusCode.NotFound => new(null, AssistantFailure.NotFound),
                HttpStatusCode.Conflict => new(null, AssistantFailure.Cancelled),
                HttpStatusCode.ServiceUnavailable => new(null, AssistantFailure.Unavailable),
                HttpStatusCode.Forbidden => new(null, AssistantFailure.Forbidden),
                HttpStatusCode.Unauthorized => new(null, AssistantFailure.Misconfigured),
                _ => new(null, AssistantFailure.Unavailable)
            };
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        { return new(null, AssistantFailure.Retryable); }
        catch (HttpRequestException)
        { return new(null, AssistantFailure.Retryable); }
        catch (JsonException)
        { return new(null, AssistantFailure.Unavailable); }
    }

    public async Task<bool> CancelAsync(string correlationId, CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(_options.BaseUrl) || string.IsNullOrWhiteSpace(_options.ApiKey))
            return false;
        // Independent timeout: the user's original HTTP request is often already cancelled.
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(3));
        using var request = new HttpRequestMessage(HttpMethod.Delete,
            $"{_options.BaseUrl.TrimEnd('/')}/ask/{Uri.EscapeDataString(correlationId)}");
        request.Headers.Add("X-Internal-Api-Key", _options.ApiKey);
        request.Headers.Add("X-Correlation-Id", correlationId);
        try
        {
            var client = _httpClientFactory.CreateClient(HttpClientName);
            client.Timeout = Timeout.InfiniteTimeSpan;
            // Cancellation needs only the status, never the provider body.
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, timeout.Token);
            if (!response.IsSuccessStatusCode)
                _logger.LogWarning("AI cancellation rejected for {CorrelationId} with {StatusCode}",
                    correlationId, (int)response.StatusCode);
            return response.IsSuccessStatusCode;
        }
        catch (OperationCanceledException)
        {
            _logger.LogWarning("AI cancellation timed out for {CorrelationId}", correlationId);
            return false;
        }
        catch (HttpRequestException ex)
        {
            _logger.LogWarning("AI cancellation failed ({ExceptionType}) for {CorrelationId}",
                ex.GetType().Name, correlationId);
            return false;
        }
    }
}
