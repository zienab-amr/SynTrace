using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using SynTrace.Api.Authorization;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Infrastructure.Services;

namespace SynTrace.Api.Controllers;

[ApiController]
[Authorize]
[HasPermission(PermissionKeys.Onboarding.Manage)]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/onboarding")]
public sealed class OnboardingController(OrganizationOnboardingService onboarding) : ControllerBase
{
    [HttpGet]
    public async Task<IActionResult> Get(CancellationToken ct) =>
        Ok(await onboarding.GetAsync(ct));

    [HttpPut("progress")]
    public async Task<IActionResult> SaveProgress([FromBody] SaveOrganizationOnboardingRequest request,
        CancellationToken ct) => Ok(await onboarding.SaveAsync(request, ct));

    [HttpPut("status")]
    public async Task<IActionResult> Finish([FromBody] FinishOrganizationOnboardingRequest request,
        CancellationToken ct) => Ok(await onboarding.FinishAsync(request, ct));
}
