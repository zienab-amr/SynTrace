using SynTrace.Domain.Enums;
using System.Net;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.Exceptions;
using Microsoft.AspNetCore.WebUtilities;
using SynTrace.Application.Contracts.Integrations.GitHub;
using SynTrace.Infrastructure.Integrations.GitHub;

namespace SynTrace_api.Controllers;

[ApiController]
[Authorize]
[Route("api/integrations/github")]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
public sealed class GitHubOAuthController(
    IGitHubOAuthService github,
    IConfiguration configuration,
    SynTrace.Domain.Interfaces.IOAuthStateRepository oauthStates) : ControllerBase
{
    [HasPermission(PermissionKeys.GitHub.ManageCompanyConnection)]
    [HttpGet("connect")]
    public Task<IActionResult> ConnectCompany(CancellationToken ct, [FromQuery] string? platform = null) =>
        StartAsync(GitHubConnectMode.InstallCompany, platform, ct);

    [HasPermission(PermissionKeys.GitHub.ManageCompanyConnection)]
    [HttpGet("authorize-company")]
    public Task<IActionResult> AuthorizeExistingCompanyInstallation(CancellationToken ct, [FromQuery] string? platform = null) =>
        StartAsync(GitHubConnectMode.ExistingCompanyInstallation, platform, ct);

    [HasPermission(PermissionKeys.GitHub.ConnectPersonal)]
    [HttpGet("connect-employee")]
    public Task<IActionResult> ConnectEmployee(CancellationToken ct, [FromQuery] string? platform = null) =>
        StartAsync(GitHubConnectMode.EmployeeIdentity, platform, ct);

    private Task<IActionResult> StartAsync(GitHubConnectMode mode, string? platform, CancellationToken ct) =>
        RunAsync(async () =>
        {
            if (!OAuthFrontendRedirectResolver.TryParsePlatform(platform, out var client))
                return BadRequest(new { message = "Unsupported client platform." });
            if (OAuthFrontendRedirectResolver.Resolve(configuration, IntegrationProvider.GitHub, client) is null)
                return StatusCode(503, new { message = "GitHub frontend callback is not configured." });
            return Ok(await github.StartAsync(mode, ct, client));
        }, ct);

    [AllowAnonymous]
    [HttpGet("callback")]
    public Task<IActionResult> Callback([FromQuery] string? state, [FromQuery] string? code,
        [FromQuery(Name = "setup_action")] string? setupAction, [FromQuery] string? error, CancellationToken ct) =>
        RunAsync(async () =>
        {
            Response.Headers["Referrer-Policy"] = "no-referrer";
            if (!string.IsNullOrWhiteSpace(error))
            {
                if (string.IsNullOrWhiteSpace(state)) return BadRequest(new { message = "Missing OAuth state." });
                var cancelled = await oauthStates.TryConsumeAsync(state, IntegrationProvider.GitHub, cancellationToken: ct);
                if (cancelled is null) return BadRequest(new { message = "Invalid or expired OAuth state." });
                var target = OAuthFrontendRedirectResolver.Resolve(configuration, IntegrationProvider.GitHub, cancelled.Platform);
                if (target is null) return StatusCode(503, new { message = "GitHub frontend callback is not configured." });
                var status = OAuthFrontendRedirectResolver.ProviderErrorStatus(error);
                return Redirect(OAuthFrontendRedirectResolver.ResultUrl(target, status,
                    status == "failed" ? "providerFailed" : null));
            }
            if (string.IsNullOrWhiteSpace(state) || state.Length > 128)
                return BadRequest(new { message = "GitHub did not return a valid linking state." });

            var result = await github.CallbackAsync(state, code, setupAction, ct);
            var destination = OAuthFrontendRedirectResolver.Resolve(configuration, IntegrationProvider.GitHub, result.Platform);
            if (destination is null)
            {
                return StatusCode(503, new { message = "The GitHub completion page is not configured." });
            }

            return Redirect(OAuthFrontendRedirectResolver.ResultUrl(destination, result.Status,
                completionId: result.CompletionId));
        }, ct);

    [HttpGet("pending")]
    public Task<IActionResult> Pending([FromQuery] string completionId, CancellationToken ct) =>
        RunAsync(async () => Ok(await github.PendingAsync(completionId, ct)), ct);

    [HttpPost("complete")]
    public Task<IActionResult> Complete([FromBody] CompleteGitHubConnection request, CancellationToken ct) =>
        RunAsync(async () =>
        {
            var personal = await github.CompleteAsync(request.CompletionId, request.InstallationId,
                ct, request.LinkPersonalAccount);
            // Legacy clients expect 204; explicit opt-in receives the outcome.
            if (!request.LinkPersonalAccount) return NoContent();
            return Ok(new { personalLink = personal });
        }, ct);

    [HasPermission(PermissionKeys.GitHub.ManageCompanyConnection)]
    [HttpGet("company")]
    public Task<IActionResult> CompanyStatus(CancellationToken ct) =>
        RunAsync(async () => Ok(await github.CompanyStatusAsync(ct)), ct);

    [HasPermission(PermissionKeys.GitHub.ManageCompanyConnection)]
    [HttpDelete("company")]
    public Task<IActionResult> DisconnectCompany(CancellationToken ct) =>
        RunAsync(async () =>
        {
            await github.DisconnectCompanyAsync(ct);
            return NoContent();
        }, ct);

    [HttpGet("employee")]
    public Task<IActionResult> EmployeeIdentity(CancellationToken ct) =>
        RunAsync(async () => Ok(await github.EmployeeStatusAsync(ct)), ct);

    [HttpDelete("employee")]
    public Task<IActionResult> DisconnectEmployee(CancellationToken ct) =>
        RunAsync(async () =>
        {
            await github.DisconnectEmployeeAsync(ct);
            return NoContent();
        }, ct);

    [HasPermission(PermissionKeys.GitHub.ManageBindings)]
    [HttpGet("repositories")]
    public Task<IActionResult> Repositories(CancellationToken ct) =>
        RunAsync(async () => Ok(await github.RepositoriesAsync(ct)), ct);

    [HasPermission(PermissionKeys.GitHub.ReadActivity)]
    [HttpGet("projects/{projectId}")]
    public Task<IActionResult> ProjectStatus(string projectId, CancellationToken ct) =>
        RunAsync(async () => Ok(await github.ProjectStatusAsync(projectId, ct)), ct);

    [HasPermission(PermissionKeys.GitHub.ManageBindings)]
    [HttpPut("projects/{projectId}/repository")]
    public Task<IActionResult> MapRepository(string projectId, [FromBody] MapGitHubRepository request, CancellationToken ct) =>
        RunAsync(async () => Ok(await github.MapRepositoryAsync(projectId, request.RepositoryId, ct)), ct);

    [HasPermission(PermissionKeys.GitHub.ManageBindings)]
    [HttpDelete("projects/{projectId}/repository")]
    public Task<IActionResult> UnmapRepository(string projectId, CancellationToken ct) =>
        RunAsync(async () =>
        {
            await github.UnmapRepositoryAsync(projectId, ct);
            return NoContent();
        }, ct);

    [HasPermission(PermissionKeys.GitHub.Sync)]
    [HttpPost("projects/{projectId}/sync")]
    public Task<IActionResult> ResyncProject(string projectId, CancellationToken ct) =>
        RunAsync(async () =>
        {
            await github.RequestProjectSyncAsync(projectId, ct);
            return Accepted(new { status = "pending" });
        }, ct);

    private async Task<IActionResult> RunAsync(Func<Task<IActionResult>> operation, CancellationToken cancellationToken)
    {
        try
        {
            return await operation();
        }
        catch (OAuthCallbackFailureException exception)
        {
            var target = OAuthFrontendRedirectResolver.Resolve(configuration, IntegrationProvider.GitHub, exception.Platform);
            if (target is null) return StatusCode(503, new { message = "GitHub frontend callback is not configured." });
            return Redirect(OAuthFrontendRedirectResolver.ResultUrl(target, "failed", exception.Reason));
        }
        catch (GitHubIntegrationException exception)
        {
            return StatusCode(exception.StatusCode, new { message = exception.Message });
        }
        catch (GitHubApiException exception) when (exception.RetryAtUtc is { } retryAt)
        {
            Response.Headers.RetryAfter = retryAt.ToString("R");
            return StatusCode(503, new { message = "GitHub is rate limiting requests. Please retry later." });
        }
        catch (GitHubApiException exception) when (exception.StatusCode is HttpStatusCode.NotFound or HttpStatusCode.UnprocessableEntity)
        {
            return StatusCode(409, new { message = "GitHub no longer grants access to that installation or repository." });
        }
        catch (GitHubApiException exception) when (exception.StatusCode == HttpStatusCode.ServiceUnavailable)
        {
            return StatusCode(503, new { message = exception.Message });
        }
        catch (UnauthorizedAccessException)
        {
            return Forbid();
        }
        catch (HttpRequestException)
        {
            return StatusCode(502, new { message = "GitHub could not complete the request. Check the connection and try again." });
        }
        catch (OperationCanceledException) when (!cancellationToken.IsCancellationRequested)
        {
            return StatusCode(504, new { message = "GitHub did not answer in time. Please try again." });
        }
    }
}

public sealed record CompleteGitHubConnection(string CompletionId, long? InstallationId, bool LinkPersonalAccount = false);
public sealed record MapGitHubRepository(long RepositoryId);
