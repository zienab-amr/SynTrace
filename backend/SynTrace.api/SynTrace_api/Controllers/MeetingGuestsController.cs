using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using SynTrace.Application.Contracts.Meetings;

namespace SynTrace.Api.Controllers;

[ApiController]
[AllowAnonymous]
[EnableRateLimiting("meeting-guest")]
[Route("api/meeting-guests")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class MeetingGuestsController(IMeetingGuestService guests) : ControllerBase
{
    [HttpPost("join")]
    [RequestSizeLimit(8192)]
    public Task<JoinMeetingRoomResponse> Join(JoinMeetingGuestRequest request, CancellationToken ct) =>
        guests.JoinAsync(request, ct);

    [HttpPut("consent")]
    [RequestSizeLimit(4096)]
    public Task<MeetingConsentResponse> Consent(UpdateGuestConsentRequest request, CancellationToken ct) =>
        guests.UpdateConsentAsync(request, ct);

    [HttpPost("leave")]
    [RequestSizeLimit(4096)]
    public async Task<IActionResult> Leave(LeaveMeetingGuestRequest request, CancellationToken ct)
    {
        await guests.LeaveAsync(request, ct);
        return NoContent();
    }
}
