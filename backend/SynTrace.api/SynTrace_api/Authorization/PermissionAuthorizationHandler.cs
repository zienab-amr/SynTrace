using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using SynTrace.Application.Contracts.Authorization;

namespace SynTrace.Api.Authorization;

public sealed class PermissionAuthorizationHandler(
    IEffectivePermissionService permissions,
    IHttpContextAccessor httpContextAccessor)
    : AuthorizationHandler<PermissionRequirement>
{
    protected override async Task HandleRequirementAsync(
        AuthorizationHandlerContext context, PermissionRequirement requirement)
    {
        var companyId = context.User.FindFirstValue("CompanyId");
        var employeeId = context.User.FindFirstValue(ClaimTypes.NameIdentifier);

        if (context.User.Identity?.IsAuthenticated != true ||
            string.IsNullOrWhiteSpace(companyId) ||
            string.IsNullOrWhiteSpace(employeeId) ||
            !PermissionCatalog.IsKnown(requirement.Permission))
        {
            context.Fail();
            return;
        }

        var ct = (context.Resource as HttpContext)?.RequestAborted
            ?? httpContextAccessor.HttpContext?.RequestAborted
            ?? CancellationToken.None;

        var snapshot = await permissions.ResolveCurrentAsync(ct);

        // The resolver reads the current HTTP principal. Match the principal being
        // authorized explicitly so a different caller's grants cannot be reused.
        if (snapshot is null ||
            !string.Equals(snapshot.CompanyId, companyId, StringComparison.Ordinal) ||
            !string.Equals(snapshot.EmployeeId, employeeId, StringComparison.Ordinal) ||
            !snapshot.Allows(requirement.Permission))
        {
            context.Fail();
            return;
        }

        // A feature grant is not proof of ownership or project access.
        // Resource-specific checks remain mandatory in the protected operation.
        context.Succeed(requirement);
    }
}
