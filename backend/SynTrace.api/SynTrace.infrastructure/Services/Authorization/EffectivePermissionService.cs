using System.Security.Claims;
using Microsoft.AspNetCore.Http;
using SynTrace.Application.Contracts.Authorization;

namespace SynTrace.Infrastructure.Services.Authorization;

public sealed class EffectivePermissionService(
    EmployeePermissionReader reader,
    IHttpContextAccessor httpContextAccessor) : IEffectivePermissionService
{
    // Scoped to the request by DI. Never store these grants in a shared or persistent cache.
    private readonly SemaphoreSlim _resolutionGate = new(1, 1);
    private ResolvedRequest? _resolved;

    private sealed record ResolvedRequest(
        HttpContext Context, ClaimsPrincipal Principal, string CompanyId, string EmployeeId,
        EffectivePermissionSnapshot? Snapshot);

    public async Task<EffectivePermissionSnapshot?> ResolveCurrentAsync(CancellationToken ct)
    {
        var context = httpContextAccessor.HttpContext;
        var principal = context?.User;
        if (principal?.Identity?.IsAuthenticated != true)
            return null;

        // Identity comes from the authenticated principal, never request input or JWT role names.
        var companyId = principal.FindFirstValue("CompanyId");
        var employeeId = principal.FindFirstValue(ClaimTypes.NameIdentifier);
        if (string.IsNullOrWhiteSpace(companyId) || string.IsNullOrWhiteSpace(employeeId))
            return null;

        if (context is null)
            return null;

        using var cancellation = CancellationTokenSource.CreateLinkedTokenSource(ct, context.RequestAborted);
        var requestCt = cancellation.Token;
        await _resolutionGate.WaitAsync(requestCt);
        try
        {
            requestCt.ThrowIfCancellationRequested();

            // Recheck the principal after waiting; never reuse a snapshot for another identity.
            bool IsSameCaller() =>
                ReferenceEquals(httpContextAccessor.HttpContext, context) &&
                ReferenceEquals(context.User, principal) &&
                principal.Identity?.IsAuthenticated == true &&
                string.Equals(principal.FindFirstValue("CompanyId"), companyId, StringComparison.Ordinal) &&
                string.Equals(principal.FindFirstValue(ClaimTypes.NameIdentifier), employeeId, StringComparison.Ordinal);

            if (!IsSameCaller())
                return null;

            if (_resolved is { } resolved)
            {
                return ReferenceEquals(resolved.Context, context) &&
                    ReferenceEquals(resolved.Principal, principal) &&
                    string.Equals(resolved.CompanyId, companyId, StringComparison.Ordinal) &&
                    string.Equals(resolved.EmployeeId, employeeId, StringComparison.Ordinal)
                    ? resolved.Snapshot
                    : null;
            }

            // Serialize the first load, including a negative result. A database exception or
            // cancellation propagates without creating a usable grant snapshot.
            var snapshot = await reader.LoadAsync(companyId, employeeId, requestCt);
            requestCt.ThrowIfCancellationRequested();
            if (!IsSameCaller())
                return null;

            _resolved = new ResolvedRequest(context, principal, companyId, employeeId, snapshot);
            return snapshot;
        }
        finally
        {
            _resolutionGate.Release();
        }
    }

}
