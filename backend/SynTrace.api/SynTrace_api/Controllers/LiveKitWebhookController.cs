using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Application.Contracts.Meetings;

namespace SynTrace.Api.Controllers;

[ApiController]
[AllowAnonymous]
[Route("api/webhooks/livekit")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class LiveKitWebhookController(ILiveKitWebhookReceiver receiver) : ControllerBase
{
    private const int MaxBodyBytes = 262144;

    [HttpPost]
    [RequestSizeLimit(MaxBodyBytes)]
    public async Task<IActionResult> Receive(CancellationToken ct)
    {
        if (Request.ContentLength > MaxBodyBytes)
            return StatusCode(413);

        if (!Request.Headers.TryGetValue("Authorization", out var authorization) || authorization.Count != 1)
            return Unauthorized();

        // Verify the signature against the exact bytes sent by LiveKit.
        // Do not use MVC JSON binding or reserialize the signed payload.
        using var body = new MemoryStream();
        var buffer = new byte[8192];
        int count;
        while ((count = await Request.Body.ReadAsync(buffer.AsMemory(), ct)) != 0)
        {
            if (body.Length + count > MaxBodyBytes)
                return StatusCode(413);
            await body.WriteAsync(buffer.AsMemory(0, count), ct);
        }

        await receiver.ReceiveAsync(body.ToArray(), authorization[0], ct);
        return Ok();
    }
}
