using SynTrace.Domain.Enums;
using SynTrace.Application.Contracts.Integrations.Jira;
using MediatR;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using Microsoft.AspNetCore.WebUtilities;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.Exceptions;
using SynTrace.Application.Features.Integrations.Jira.Commands.CallBack;
using SynTrace.Application.Features.Integrations.Jira.Commands.CompleteCompanyJiraConnection;
using SynTrace.Application.Features.Integrations.Jira.Commands.ConnectEmployeeJira;
using SynTrace.Application.Features.Integrations.Jira.Queries.ConnectJira;
using SynTrace.Application.Features.Integrations.Jira.Queries.GetPendingCompanyJiraSites;

namespace SynTrace_api.Controllers
{
    [Route("api/integrations/[controller]")]
    [ApiController]
    [ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
    public class JiraController : ControllerBase
    {
        private readonly IMediator _mediator;
        private readonly IConfiguration _configuration;
        private readonly SynTrace.Domain.Interfaces.IOAuthStateRepository _oauthStates;

        public JiraController(
            IMediator mediator,
            IConfiguration configuration,
            SynTrace.Domain.Interfaces.IOAuthStateRepository oauthStates)
        {
            _mediator = mediator;
            _configuration = configuration;
            _oauthStates = oauthStates;
        }

        [HasPermission(PermissionKeys.Jira.ManageCompanyConnection)]
        [HttpGet("connect-jira")]
        public async Task<IActionResult> ConnectJira([FromQuery] string? platform = null)
        {
            if (!OAuthFrontendRedirectResolver.TryParsePlatform(platform, out var client))
                return BadRequest(new { message = "Unsupported client platform." });
            if (OAuthFrontendRedirectResolver.Resolve(_configuration, IntegrationProvider.Jira, client) is null)
                return StatusCode(503, new { message = "Jira frontend callback is not configured." });
            var query = new ConnectCompanyJiraCommand(client);
            try
            {
                var result = await _mediator.Send(query);
                return Ok(result);
            }
            catch (CompanyJiraConnectionAlreadyExistsException ex)
            {
                return Conflict(ex.Message);
            }
        }

        [HasPermission(PermissionKeys.Jira.ConnectPersonal)]
        [HttpGet("connect-employee-jira")]
        public async Task<IActionResult> ConnectEmployeeJira([FromQuery] string? platform = null)
        {
            if (!OAuthFrontendRedirectResolver.TryParsePlatform(platform, out var client))
                return BadRequest(new { message = "Unsupported client platform." });
            if (OAuthFrontendRedirectResolver.Resolve(_configuration, IntegrationProvider.Jira, client) is null)
                return StatusCode(503, new { message = "Jira frontend callback is not configured." });
            var query = new ConnectEmployeeJiraCommand(client);
            try
            {
                var result = await _mediator.Send(query);
                return Ok(result);
            }
            catch (EmployeeJiraConnectionAlreadyExistsException ex)
            {
                return Conflict(ex.Message);
            }
        }

        [Authorize]
        [HttpDelete("employee")]
        public async Task<IActionResult> DisconnectEmployeeJira(
            [FromServices] IJiraOAuthService jira, CancellationToken cancellationToken)
        {
            await jira.DisconnectEmployeeJiraAsync(cancellationToken);
            return NoContent();
        }

        [AllowAnonymous]
        [HttpGet("callback")]
        public async Task<IActionResult> CallBack(
        [FromQuery] string? code,
        [FromQuery] string? state,
        [FromQuery] string? error,
        CancellationToken cancellationToken)
        {
            Response.Headers["Referrer-Policy"] = "no-referrer";
            if (!string.IsNullOrWhiteSpace(error))
            {
                if (string.IsNullOrWhiteSpace(state)) return BadRequest("Missing OAuth state.");
                var cancelled = await _oauthStates.TryConsumeAsync(state, IntegrationProvider.Jira, cancellationToken: cancellationToken);
                if (cancelled is null) return BadRequest("Invalid or expired OAuth state.");
                var target = OAuthFrontendRedirectResolver.Resolve(_configuration, IntegrationProvider.Jira, cancelled.Platform);
                if (target is null) return StatusCode(503, new { message = "Jira frontend callback is not configured." });
                Response.Headers["Referrer-Policy"] = "no-referrer";
                var status = OAuthFrontendRedirectResolver.ProviderErrorStatus(error);
                return Redirect(OAuthFrontendRedirectResolver.ResultUrl(target, status,
                    status == "failed" ? "providerFailed" : null));
            }

            if (string.IsNullOrWhiteSpace(state) || state.Length > 128)
            {
                return BadRequest("Missing OAuth callback parameters.");
            }

            try
            {
                var result = await _mediator.Send(
                    new CallBackCommand
                    {
                        Code = code ?? string.Empty,
                        State = state
                    },
                    cancellationToken);

                Response.Headers["Referrer-Policy"] = "no-referrer";
                var frontendRedirectUri = OAuthFrontendRedirectResolver.Resolve(
                    _configuration, IntegrationProvider.Jira, result.Platform);

                if (string.IsNullOrWhiteSpace(frontendRedirectUri))
                {
                    return StatusCode(StatusCodes.Status500InternalServerError,
                        new { message = "Frontend redirect URI is not configured." });
                }

                return Redirect(OAuthFrontendRedirectResolver.ResultUrl(frontendRedirectUri,
                    result.RequiresSiteSelection ? "select-site" : "success", pendingId: result.PendingId));
            }
            catch (OAuthCallbackFailureException ex)
            {
                var target = OAuthFrontendRedirectResolver.Resolve(_configuration, IntegrationProvider.Jira, ex.Platform);
                if (target is null) return StatusCode(503, new { message = "Jira frontend callback is not configured." });
                return Redirect(OAuthFrontendRedirectResolver.ResultUrl(target, "failed", ex.Reason));
            }
            catch (CompanyJiraConnectionAlreadyExistsException ex)
            {
                return Conflict(new { message = ex.Message });
            }
            catch (EmployeeJiraConnectionAlreadyExistsException ex)
            {
                return Conflict(new { message = ex.Message });
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { message = ex.Message });
            }
            catch (InvalidOperationException ex)
            {
                return BadRequest(new { message = ex.Message });
            }
        }

        [HasPermission(PermissionKeys.Jira.ManageCompanyConnection)]
        [HttpGet("pending-company-sites")]
        public async Task<IActionResult> GetPendingCompanySites(
    [FromQuery] string pendingId,
    CancellationToken cancellationToken)
        {
            try
            {
                var sites = await _mediator.Send(
                    new GetPendingCompanyJiraSitesQuery(pendingId),
                    cancellationToken);

                return Ok(sites);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { message = ex.Message });
            }
            catch (InvalidOperationException ex)
            {
                return StatusCode(StatusCodes.Status410Gone,
                    new { message = ex.Message });
            }
            catch (UnauthorizedAccessException)
            {
                return Forbid();
            }
        }

        [HasPermission(PermissionKeys.Jira.ManageCompanyConnection)]
        [HttpPost("complete-company-connection")]
        public async Task<IActionResult> CompleteCompanyConnection(
            [FromBody] CompleteCompanyJiraConnectionRequest request,
            CancellationToken cancellationToken)
        {
            try
            {
                var personal = await _mediator.Send(
                    new CompleteCompanyJiraConnectionCommand(
                        request.PendingId,
                        request.CloudId,
                        request.LinkPersonalAccount),
                    cancellationToken);

                return Ok(new { message = "Company Jira connection completed.", personalLink = personal });
            }
            catch (CompanyJiraConnectionAlreadyExistsException ex)
            {
                return Conflict(new { message = ex.Message });
            }
            catch (ArgumentException ex)
            {
                return BadRequest(new { message = ex.Message });
            }
            catch (InvalidOperationException ex)
            {
                return StatusCode(StatusCodes.Status410Gone,
                    new { message = ex.Message });
            }
            catch (UnauthorizedAccessException)
            {
                return Forbid();
            }
        }
    }
}
