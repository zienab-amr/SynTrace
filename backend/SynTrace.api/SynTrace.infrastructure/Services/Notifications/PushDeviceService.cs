using System.Data;
using System.Security.Claims;
using Microsoft.AspNetCore.Http;
using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using SynTrace.Application.Contracts;
using SynTrace.Application.Contracts.Authorization;
using SynTrace.Application.DTOs.Requests;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Notifications;
using SynTrace.Infrastructure.Identity;
using SynTrace.Infrastructure.Persistence.Context;
using SynTrace.Infrastructure.Services.Authorization;

namespace SynTrace.Infrastructure.Services.Notifications;

public sealed class PushDeviceService(SynTraceDbContext db, ICurrentTenant tenant,
    ICurrentEmployee employee, EmployeePermissionReader permissions,
    IDataProtectionProvider protection, IConfiguration config, IHttpContextAccessor http)
{
    internal const string ProtectionPurpose = "SynTrace.PushDevice.v1";
    internal static string Hash(string value) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(value)));

    public async Task<string> RegisterAsync(RegisterPushDeviceRequest request, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(request);
        if (request.Token is null || request.RefreshToken is null ||
            request.Platform is not ("android" or "ios") ||
            request.Token.Length is < 16 or > 4096 ||
            request.Token.Any(char.IsWhiteSpace) || request.Token.Any(char.IsControl) ||
            request.RefreshToken.Length is < 64 or > 128 || request.RefreshToken.Contains(':'))
            throw new RequestFailureException(400, "Invalid push registration.");
        if (!FcmPushSender.HasUsableCredential(config))
            throw new RequestFailureException(503, "Mobile push delivery is not configured.");
        var company = tenant.CompanyId;
        var actor = employee.EmployeeId;
        var digest = "sha256:" + Hash(request.RefreshToken);
        var now = DateTime.UtcNow;
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        if ((await permissions.LoadAsync(company, actor, ct))?.Allows(PermissionKeys.Notifications.Read) != true)
            throw new RequestFailureException(403, "Notification access is restricted.");
        var identity = JwtSessionValidator.ReadIdentity(http.HttpContext?.User);
        if (identity is null || identity.CompanyId != company || identity.EmployeeId != actor ||
            !await JwtSessionValidator.IsActiveAsync(db, identity, ct))
            throw new RequestFailureException(401, "An active refresh session is required.");
        var session = await db.RefreshTokens.AsNoTracking().Where(t => t.Id == identity.SessionId &&
            t.EmployeeId == actor && t.RevokedOn == null && t.ExpiredDate > now)
            .Select(t => new { t.Id, t.Token }).SingleOrDefaultAsync(ct);
        if (session is null || session.Id != identity.SessionId ||
            !string.Equals(session.Token, digest, StringComparison.Ordinal))
            throw new RequestFailureException(401, "An active refresh session is required.");
        var hash = Hash(request.Token);
        var devices = db.Set<PushDevice>();
        var device = await devices.SingleOrDefaultAsync(d => d.TokenHash == hash, ct);
        if (device is not null && device.Enabled &&
            (device.CompanyId != company || device.EmployeeId != actor))
        {
            // Active sessions cannot claim one another's token. An inactive
            // registration may be reused after logout or expiration.
            if (await db.RefreshTokens.AnyAsync(t => t.Id == device.RefreshTokenId &&
                t.EmployeeId == device.EmployeeId && t.RevokedOn == null && t.ExpiredDate > now, ct))
                throw new RequestFailureException(409, "Device registration is unavailable.");
        }
        if (device is null)
        {
            device = new PushDevice { TokenHash = hash };
            devices.Add(device);
        }
        if (!device.Enabled || device.CompanyId != company || device.EmployeeId != actor ||
            device.RefreshTokenId != session.Id || device.SessionVersion != identity.Version)
            device.RegistrationId = Guid.NewGuid().ToString("N");
        device.CompanyId = company;
        device.EmployeeId = actor;
        device.RefreshTokenId = session.Id;
        device.SessionVersion = identity.Version;
        device.Platform = request.Platform;
        device.ProtectedToken = protection.CreateProtector(ProtectionPurpose).Protect(request.Token);
        device.UpdatedAtUtc = now;
        device.Enabled = true;
        await db.SaveChangesAsync(ct);
        await tx.CommitAsync(ct);
        return hash;
    }

    public async Task UnregisterAsync(string id, CancellationToken ct)
    {
        if (id.Length != 64 || !id.All(Uri.IsHexDigit))
            throw new RequestFailureException(400, "Invalid device ID.");
        var identity = JwtSessionValidator.ReadIdentity(http.HttpContext?.User);
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        if (identity is null || identity.CompanyId != tenant.CompanyId ||
            identity.EmployeeId != employee.EmployeeId ||
            !await JwtSessionValidator.IsActiveAsync(db, identity, ct))
            throw new RequestFailureException(401, "An active refresh session is required.");
        // A delayed unregister must not disable a registration moved to another
        // session. Cleanup remains available without Notifications.Read.
        await db.Set<PushDevice>().Where(d => d.TokenHash == id && d.CompanyId == identity.CompanyId &&
            d.EmployeeId == identity.EmployeeId && d.RefreshTokenId == identity.SessionId &&
            d.SessionVersion == identity.Version)
            .ExecuteUpdateAsync(s => s.SetProperty(d => d.Enabled, false)
                .SetProperty(d => d.ProtectedToken, string.Empty), ct);
        await tx.CommitAsync(ct);
    }
}
