using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Infrastructure.Services.Notifications;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/notifications/devices")]
public sealed class PushDevicesController(PushDeviceService devices, IConfiguration config) : ControllerBase
{
    [HttpGet("status")]
    [HasPermission(PermissionKeys.Notifications.Read)]
    public IActionResult Status() => Ok(new { enabled = FcmPushSender.HasUsableCredential(config) });

    [HttpPost]
    [HasPermission(PermissionKeys.Notifications.Read)]
    public async Task<IActionResult> Register([FromBody] RegisterPushDeviceRequest request, CancellationToken ct)
        => Ok(new { deviceId = await devices.RegisterAsync(request, ct) });

    // Allow owner cleanup even after the feature grant has been removed.
    [HttpDelete("{deviceId}")]
    public async Task<IActionResult> Unregister(string deviceId, CancellationToken ct)
    {
        await devices.UnregisterAsync(deviceId, ct);
        return NoContent();
    }
}
