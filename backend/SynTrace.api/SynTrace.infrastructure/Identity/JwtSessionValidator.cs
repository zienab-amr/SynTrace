using System.Security.Claims;
using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Infrastructure.Identity;

public static class JwtSessionValidator
{
    public const string VersionClaim = "syntrace_session_version";
    public const string SessionIdClaim = "syntrace_session_id";

    public static string Version(string stamp) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(stamp)));

    public static async Task ValidateAsync(TokenValidatedContext context)
    {
        var principal = context.Principal;
        var employeeId = principal?.FindFirstValue(ClaimTypes.NameIdentifier);
        var companyId = principal?.FindFirstValue("CompanyId");
        var claimedVersion = principal?.FindFirstValue(VersionClaim);
        var sessionId = principal?.FindFirstValue(SessionIdClaim);
        if (string.IsNullOrEmpty(employeeId) || string.IsNullOrEmpty(companyId) ||
            claimedVersion is not { Length: 64 } || !Guid.TryParseExact(sessionId, "D", out _))
        {
            context.Fail("Sign in again.");
            return;
        }

        var db = context.HttpContext.RequestServices.GetRequiredService<SynTraceDbContext>();
        var now = DateTime.UtcNow;
        var stamp = await db.Employees.AsNoTracking()
            .Where(x => x.Id == employeeId && x.CompanyId == companyId &&
                db.Companies.Any(c => c.CompanyId == companyId && c.SuspendedAtUtc == null) &&
                db.RefreshTokens.Any(t => t.Id == sessionId && t.EmployeeId == x.Id &&
                    t.RevokedOn == null && t.ExpiredDate > now))
            .Select(x => x.SecurityStamp).SingleOrDefaultAsync(context.HttpContext.RequestAborted);
        if (string.IsNullOrEmpty(stamp) || !CryptographicOperations.FixedTimeEquals(
                Encoding.ASCII.GetBytes(claimedVersion), Encoding.ASCII.GetBytes(Version(stamp))))
            context.Fail("Sign in again.");
    }
}
