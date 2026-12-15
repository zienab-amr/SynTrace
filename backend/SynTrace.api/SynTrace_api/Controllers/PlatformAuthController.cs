using System.ComponentModel.DataAnnotations;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;
using SynTrace.Api.Authorization;

namespace SynTrace.Api.Controllers;

[ApiController]
[Route("api/platform/auth")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class PlatformAuthController(PlatformBrowserSessions sessions,
    ILogger<PlatformAuthController> logger) : ControllerBase
{
    public sealed record LoginRequest(
        [property: Required, StringLength(64)] string OperatorId,
        [property: Required, StringLength(256, MinimumLength = 16)] string Password,
        [property: Required, StringLength(6, MinimumLength = 6)] string Code);

    [AllowAnonymous]
    [HttpPost("login")]
    [EnableRateLimiting("platform-login")]
    public IActionResult Login([FromBody] LoginRequest request)
    {
        if (!sessions.IsEnabled) return StatusCode(503);
        if (!sessions.IsTrustedMutation(Request)) return StatusCode(403);
        var result = sessions.Login(request.OperatorId, request.Password, request.Code);
        if (result is null)
        {
            logger.LogWarning("Platform browser login rejected.");
            return Unauthorized(new { message = "Invalid credentials or temporarily restricted login." });
        }
        // Rotate the session on every successful login.
        sessions.Revoke(Request);
        Response.Cookies.Append(PlatformBrowserSessions.CookieName, result.Token,
            PlatformBrowserSessions.Cookie(result.Session.ExpiresAtUtc));
        logger.LogInformation("Platform browser login succeeded for {OperatorId}.", result.Session.OperatorId);
        return Ok(new { operatorId = result.Session.OperatorId, role = "Admin", expiresAtUtc = result.Session.ExpiresAtUtc });
    }

    [Authorize(Policy = PlatformOperatorAuthenticationHandler.PolicyName)]
    [HttpGet("me")]
    [EnableRateLimiting("platform-admin")]
    public IActionResult Me()
    {
        var session = sessions.Authenticate(Request);
        return session is null ? Unauthorized() : Ok(new
        {
            operatorId = session.OperatorId, role = "Admin", expiresAtUtc = session.ExpiresAtUtc
        });
    }

    // Cleanup must work after expiry, password rotation or credential removal.
    [AllowAnonymous]
    [HttpPost("logout")]
    [EnableRateLimiting("platform-login")]
    public IActionResult Logout()
    {
        if (!sessions.IsTrustedMutation(Request)) return StatusCode(403);
        sessions.Revoke(Request);
        Response.Cookies.Delete(PlatformBrowserSessions.CookieName, PlatformBrowserSessions.Cookie());
        return NoContent();
    }
}
