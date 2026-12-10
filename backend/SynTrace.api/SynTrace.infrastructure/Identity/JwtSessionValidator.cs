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

    public sealed record SessionIdentity(string CompanyId, string EmployeeId, string SessionId, string Version);

    // Only extract identities from an already validated authentication principal.
    // For long-lived transports the resulting identity must still be rechecked in SQL.
    public static SessionIdentity? ReadIdentity(ClaimsPrincipal? principal)
    {
        var employeeId = principal?.FindFirstValue(ClaimTypes.NameIdentifier);
        var companyId = principal?.FindFirstValue("CompanyId");
        var claimedVersion = principal?.FindFirstValue(VersionClaim);
        var sessionId = principal?.FindFirstValue(SessionIdClaim);
        if (principal?.Identity?.IsAuthenticated != true ||
            string.IsNullOrEmpty(employeeId) || string.IsNullOrEmpty(companyId) ||
            claimedVersion is not { Length: 64 } ||
            !claimedVersion.All(c => char.IsAsciiDigit(c) || c is >= 'A' and <= 'F') ||
            !Guid.TryParseExact(sessionId, "D", out _))
            return null;
        return new(companyId, employeeId, sessionId!, claimedVersion);
    }

    public static async Task<bool> IsActiveAsync(SynTraceDbContext db, SessionIdentity identity,
        CancellationToken ct)
    {
        var now = DateTime.UtcNow;
        var row = await db.Employees.IgnoreQueryFilters().AsNoTracking()
            .Where(x => x.Id == identity.EmployeeId && x.CompanyId == identity.CompanyId &&
                db.Companies.IgnoreQueryFilters().Any(c => c.CompanyId == x.CompanyId && c.SuspendedAtUtc == null) &&
                db.RefreshTokens.Any(t => t.Id == identity.SessionId && t.EmployeeId == x.Id &&
                    t.RevokedOn == null && t.ExpiredDate > now))
            .Select(x => new { x.Id, x.CompanyId, x.SecurityStamp }).SingleOrDefaultAsync(ct);
        return row is not null && row.Id == identity.EmployeeId && row.CompanyId == identity.CompanyId &&
            !string.IsNullOrEmpty(row.SecurityStamp) && CryptographicOperations.FixedTimeEquals(
                Encoding.ASCII.GetBytes(identity.Version), Encoding.ASCII.GetBytes(Version(row.SecurityStamp)));
    }

    public static async Task ValidateAsync(TokenValidatedContext context)
    {
        var identity = ReadIdentity(context.Principal);
        var db = context.HttpContext.RequestServices.GetRequiredService<SynTraceDbContext>();
        if (identity is null || !await IsActiveAsync(db, identity, context.HttpContext.RequestAborted))
            context.Fail("Sign in again.");
    }
}
