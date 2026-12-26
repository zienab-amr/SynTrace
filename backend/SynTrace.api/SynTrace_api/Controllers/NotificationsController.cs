using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Infrastructure.Services.Notifications;

namespace SynTrace.Api.Controllers;
[ApiController]
[Authorize]
[HasPermission(PermissionKeys.Notifications.Read)]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/notifications")]
public sealed class NotificationsController(NotificationService notifications) : ControllerBase
{
    [HttpGet]
    public async Task<IActionResult> List([FromQuery] NotificationQuery query, CancellationToken ct)
        => Ok(await notifications.ListAsync(query, ct));
    [HttpGet("unread-count")]
    public async Task<IActionResult> Unread(CancellationToken ct)
        => Ok(new { unreadCount = await notifications.UnreadAsync(ct) });
    [HttpPut("{id}/read")]
    public async Task<IActionResult> SetRead(string id, [FromBody] SetNotificationReadRequest request, CancellationToken ct)
    {
        if (request.IsRead is not bool read) return BadRequest();
        await notifications.SetReadAsync(id, read, ct);
        return NoContent();
    }
    [HttpPost("read-all")]
    public async Task<IActionResult> ReadAll(CancellationToken ct)
        => Ok(new { changedCount = await notifications.MarkAllReadAsync(ct) });
    [HttpGet("preferences")]
    public async Task<IActionResult> GetPreferences(CancellationToken ct)
        => Ok(await notifications.GetPreferencesAsync(ct));
    [HttpPut("preferences")]
    public async Task<IActionResult> SavePreferences([FromBody] SetNotificationPreferencesRequest request, CancellationToken ct)
        => Ok(await notifications.SavePreferencesAsync(request, ct));
}
