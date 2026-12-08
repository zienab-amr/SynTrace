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

    [HttpPost("{id:guid}/leave")]
    public async Task<IActionResult> Leave(Guid id, CancellationToken ct)
    {
        await rooms.LeaveAsync(id, ct);
        return NoContent();
    }

    [HttpPost("{id:guid}/end")]
    public Task<MeetingRoomResponse> End(Guid id, CancellationToken ct) =>
        rooms.EndAsync(id, ct);

    [HttpPost("{id:guid}/invitations")]
    [RequestSizeLimit(4096)]
    public Task<CreateMeetingInvitationResponse> CreateInvitation(Guid id, CreateMeetingInvitationRequest request,
        [FromServices] IMeetingGuestService guests, CancellationToken ct) =>
        guests.CreateInvitationAsync(id, request, ct);

    [HttpGet("{id:guid}/invitations")]
    public Task<MeetingInvitationPage> ListInvitations(Guid id, [FromServices] IMeetingGuestService guests,
        CancellationToken ct, [FromQuery] int page = 1, [FromQuery] int pageSize = 20) =>
        guests.ListInvitationsAsync(id, page, pageSize, ct);

    [HttpPost("{id:guid}/invitations/{invitationId:guid}/revoke")]
    public Task<MeetingInvitationResponse> RevokeInvitation(Guid id, Guid invitationId,
        [FromServices] IMeetingGuestService guests, CancellationToken ct) =>
        guests.RevokeInvitationAsync(id, invitationId, ct);

    [HttpGet("{id:guid}/capabilities")]
    public Task<MeetingRoomCapabilities> Capabilities(Guid id,
        [FromServices] IMeetingParticipantService participants, CancellationToken ct) =>
        participants.GetCapabilitiesAsync(id, ct);

    [HttpGet("{id:guid}/participants")]
    public Task<MeetingParticipantPage> Participants(Guid id,
        [FromServices] IMeetingParticipantService participants, CancellationToken ct,
        [FromQuery] int page = 1, [FromQuery] int pageSize = 50) =>
        participants.ListAsync(id, page, pageSize, ct);

    [HttpPost("{id:guid}/participants/{participantId:guid}/remove")]
    public async Task<IActionResult> RemoveParticipant(Guid id, Guid participantId,
        [FromServices] IMeetingParticipantService participants, CancellationToken ct)
    {
        await participants.RemoveAsync(id, participantId, ct);
        return NoContent();
    }

    [HttpPut("{id:guid}/consent")]
    [RequestSizeLimit(4096)]
    public Task<MeetingConsentResponse> UpdateConsent(Guid id, UpdateMeetingConsentRequest request,
        [FromServices] IMeetingParticipantService participants, CancellationToken ct) =>
        participants.UpdateOwnConsentAsync(id, request, ct);

    [HttpGet("{id:guid}/transcript")]
    public Task<MeetingTranscriptPage> Transcript(Guid id,
        [FromServices] IMeetingTranscriptService transcript, CancellationToken ct,
        [FromQuery] long after = 0, [FromQuery] int take = 100) =>
        transcript.ReadAsync(id, after, take, ct);

    [HttpGet("{id:guid}/copilot")]
    public Task<MeetingCopilotState> Copilot(Guid id, [FromServices] IMeetingCopilotService copilot, CancellationToken ct) =>
        copilot.GetAsync(id, ct);

    [HttpGet("{id:guid}/copilot/recovered-answer/{operationId:guid}")]
    public Task<MeetingRecoveredAnswer> RecoveredAnswer(Guid id, Guid operationId,
        [FromServices] IMeetingCopilotService copilot, CancellationToken ct) =>
        copilot.ReadRecoveredAnswerAsync(id, operationId, ct);

    [HttpPost("{id:guid}/copilot/ask")]
    [RequestSizeLimit(4096)]
    public Task<MeetingCopilotActionResponse> AskCopilot(Guid id, MeetingCopilotQuestion request,
        [FromServices] IMeetingCopilotService copilot, CancellationToken ct) =>
        copilot.AskAsync(id, request, ct);

    [HttpPost("{id:guid}/copilot/dismiss")]
    [RequestSizeLimit(4096)]
    public Task<MeetingCopilotActionResponse> DismissCopilot(Guid id, MeetingCopilotDismiss request,
        [FromServices] IMeetingCopilotService copilot, CancellationToken ct) =>
        copilot.DismissAsync(id, request, ct);

    [HttpPost("{id:guid}/copilot/wrap-up")]
    public Task<MeetingCopilotActionResponse> WrapUpCopilot(Guid id,
        [FromServices] IMeetingCopilotService copilot, CancellationToken ct) =>
        copilot.WrapUpAsync(id, ct);

    [HttpGet("{id:guid}/finalization")]
    public Task<MeetingFinalizationState> Finalization(Guid id,
        [FromServices] SynTrace.Infrastructure.Services.Meetings.LiveRoomFinalizationProcessor finalization, CancellationToken ct) =>
        finalization.ReadStateAsync(id, ct);

    [HttpPost("{id:guid}/cancel")]
    public Task<MeetingRoomResponse> Cancel(Guid id, CancellationToken ct) =>
        rooms.CancelAsync(id, ct);
}
