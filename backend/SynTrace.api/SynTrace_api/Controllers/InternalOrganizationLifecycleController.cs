using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Persistence.Context;

namespace SynTrace.Api.Controllers;

// Trusted AI worker checks before accepting or publishing tenant work.
// Suspension is not deletion; the complete company snapshot remains unchanged.
[ApiController]
[AllowAnonymous]
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/internal/organizations")]
public sealed class InternalOrganizationLifecycleController(SynTraceDbContext db,
    IOptions<AiServiceOptions> options) : ControllerBase
{
    [HttpGet("{companyId}/lifecycle")]
    public async Task<IActionResult> Read(string companyId, CancellationToken ct)
    {
        var expected = options.Value.ApiKey;
        var hasKey = Request.Headers.TryGetValue("X-Internal-Api-Key", out var provided);
        if (!hasKey || provided.Count != 1 || string.IsNullOrWhiteSpace(expected) ||
            !CryptographicOperations.FixedTimeEquals(SHA256.HashData(Encoding.UTF8.GetBytes(expected)),
                SHA256.HashData(Encoding.UTF8.GetBytes(provided.ToString()))))
            return Unauthorized();
        if (string.IsNullOrWhiteSpace(companyId) || companyId.Length > 450 || companyId != companyId.Trim())
            return BadRequest();
        var company = await db.Companies.IgnoreQueryFilters().AsNoTracking()
            .Where(c => c.CompanyId == companyId)
            .Select(c => new { c.CompanyId, c.SuspendedAtUtc, c.LifecycleRevision })
            .SingleOrDefaultAsync(ct);
        if (company is null || company.CompanyId != companyId) return NotFound();
        return Ok(new
        {
            companyId = company.CompanyId,
            status = company.SuspendedAtUtc is null ? "active" : "suspended",
            revision = company.LifecycleRevision?.ToString("N") ?? "initial"
        });
    }
}
