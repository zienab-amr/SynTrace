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
}
