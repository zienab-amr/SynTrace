using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts.Meetings;
using SynTrace.Application.Exceptions;
using SynTrace.Infrastructure.Options;

namespace SynTrace.Api.Controllers;

[ApiController]
[AllowAnonymous]
[Route("api/internal/meetings")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class InternalMeetingCaptureController(IMeetingTranscriptService transcripts,
    IOptions<AiServiceOptions> options) : ControllerBase
{
    [HttpGet("active")]
    public Task<ActiveMeetingCapturePage> Active(CancellationToken ct, [FromQuery] int page = 1,
        [FromQuery] int pageSize = 50)
    {
        AuthorizeWorker();
        return transcripts.ListActiveAsync(page, pageSize, ct);
    }

    [HttpPost("{id:guid}/capture/connect")]
    public Task<MeetingCaptureConnection> Connect(Guid id, CancellationToken ct)
    {
        AuthorizeWorker();
        return transcripts.ConnectWorkerAsync(id, ct);
    }

    [HttpGet("{id:guid}/capture/policy")]
    public Task<MeetingCapturePolicy> Policy(Guid id, CancellationToken ct)
    {
        AuthorizeWorker();
        return transcripts.GetCapturePolicyAsync(id, ct);
    }

    [HttpGet("{id:guid}/capture/drain-policy")]
    public Task<MeetingCapturePolicy> DrainPolicy(Guid id, CancellationToken ct)
    {
        AuthorizeWorker();
        return transcripts.GetDrainPolicyAsync(id, ct);
    }

    [HttpPost("{id:guid}/transcript")]
    [RequestSizeLimit(1_048_576)]
    public Task<SubmitMeetingTranscriptResponse> Submit(Guid id, SubmitMeetingTranscriptRequest request, CancellationToken ct)
    {
        AuthorizeWorker();
        return transcripts.SubmitAsync(id, request, ct);
    }

    [HttpPost("{id:guid}/capture/complete")]
    [RequestSizeLimit(4096)]
    public Task<CompleteMeetingCaptureResponse> Complete(Guid id, CompleteMeetingCaptureRequest request, CancellationToken ct)
    {
        AuthorizeWorker();
        return transcripts.CompleteCaptureAsync(id, request, ct);
    }

    [HttpGet("{id:guid}/analysis/transcript")]
    public Task<MeetingAnalysisTranscriptPage> AnalysisTranscript(Guid id, [FromQuery] string sessionId,
        [FromQuery] long after, [FromHeader(Name = "X-Meeting-Operation-Id")] string operationId,
        [FromServices] SynTrace.Infrastructure.Services.Meetings.MeetingAnalysisTranscriptReader reader,
        CancellationToken ct, [FromQuery] int take = 16)
    {
        AuthorizeWorker();
        return reader.ReadAsync(id, sessionId, operationId, after, take, ct);
    }

    private void AuthorizeWorker()
    {
        var expected = options.Value.ApiKey;
        if (string.IsNullOrWhiteSpace(expected) ||
            !Request.Headers.TryGetValue("X-Internal-Api-Key", out var provided) || provided.Count != 1 ||
            !CryptographicOperations.FixedTimeEquals(SHA256.HashData(Encoding.UTF8.GetBytes(expected)),
                SHA256.HashData(Encoding.UTF8.GetBytes(provided.ToString()))))
            throw new RequestFailureException(401, "Internal meeting worker authorization failed.");
    }
}
