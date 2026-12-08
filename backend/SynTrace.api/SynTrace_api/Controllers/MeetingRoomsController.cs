using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Application.Contracts.Meetings;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[Route("api/meeting-rooms")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class MeetingRoomsController(IMeetingRoomService rooms) : ControllerBase
{
    [HttpPost]
    [RequestSizeLimit(16384)]
    public async Task<ActionResult<MeetingRoomResponse>> Create(CreateMeetingRoomRequest request, CancellationToken ct)
    {
        var room = await rooms.CreateAsync(request, ct);
        return CreatedAtAction(nameof(Get), new { id = room.Id }, room);
    }

    [HttpGet("{id:guid}")]
    public Task<MeetingRoomResponse> Get(Guid id, CancellationToken ct) =>
        rooms.GetAsync(id, ct);

    [HttpGet]
    public Task<MeetingRoomPage> List([FromQuery] string projectId, CancellationToken ct,
        [FromQuery] int page = 1, [FromQuery] int pageSize = 20) =>
        rooms.ListAsync(projectId, page, pageSize, ct);

    [HttpPost("{id:guid}/start")]
    public Task<MeetingRoomResponse> Start(Guid id, CancellationToken ct) =>
        rooms.StartAsync(id, ct);

    [HttpPost("{id:guid}/join")]
    [RequestSizeLimit(4096)]
    public Task<JoinMeetingRoomResponse> Join(Guid id, JoinMeetingRoomRequest request, CancellationToken ct) =>
        rooms.JoinAsync(id, request, ct);

    [HttpPost("{id:guid}/cancel")]
    public Task<MeetingRoomResponse> Cancel(Guid id, CancellationToken ct) =>
        rooms.CancelAsync(id, ct);
}
