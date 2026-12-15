using Microsoft.AspNetCore.Authorization;
using Microsoft.Extensions.Options;

namespace SynTrace.Api.Authorization;

public sealed class PermissionPolicyProvider(IOptions<AuthorizationOptions> options)
    : DefaultAuthorizationPolicyProvider(options)
{
    public const string Prefix = "Permission:";

    public override Task<AuthorizationPolicy?> GetPolicyAsync(string policyName)
    {
        // Existing policies, including CurrentCompanyAdmin, are resolved by ASP.NET Core.
        if (!policyName.StartsWith(Prefix, StringComparison.Ordinal))
            return base.GetPolicyAsync(policyName);

        var permission = policyName[Prefix.Length..];

        // Even an unknown key resolves to a protected policy. The handler denies it
        // instead of allowing access or throwing a missing-policy exception.
        var policy = new AuthorizationPolicyBuilder()
            .RequireAuthenticatedUser()
            .AddRequirements(new PermissionRequirement(permission))
            .Build();

        return Task.FromResult<AuthorizationPolicy?>(policy);
    }
}
