using System.ComponentModel.DataAnnotations;
using System.Data;
using Microsoft.EntityFrameworkCore;
using SynTrace.Infrastructure.Persistence.Context;
using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using MediatR;
using SynTrace.Application.Features.Knowledge.Queries.GetKnowledgeCompanies;
using Microsoft.Extensions.Options;
using SynTrace.Application.Contracts.Knowledge;
using SynTrace.Infrastructure.Options;
using SynTrace.Infrastructure.Services.Knowledge;

namespace SynTrace.Api.Controllers;

[ApiController]
[AllowAnonymous] // The existing AI service key is required on every action.
[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[Route("api/internal/knowledge")]
public sealed class InternalKnowledgeController(KnowledgeSourceService sources, IOptions<AiServiceOptions> options,
    IMediator mediator, SynTraceDbContext db) : ControllerBase
{
    [HttpGet("companies")]
    public Task<IActionResult> Companies(CancellationToken ct) =>
        RunAsync(async () => Ok(new { items = await mediator.Send(new GetKnowledgeCompaniesQuery(), ct) }));

    [HttpGet("pending")]
    public Task<IActionResult> Pending([FromQuery, Required, StringLength(450)] string companyId,
        [FromQuery, Range(1, 25)] int take = 5, CancellationToken ct = default) =>
        RunAsync(async () => Ok(await sources.PendingAsync(companyId, take, ct)), companyId, ct);

    [HttpPost("claim")]
    public Task<IActionResult> Claim([FromQuery, Required, StringLength(450)] string companyId, CancellationToken ct) =>
        RunAsync(async () =>
        {
            var job = await sources.ClaimAsync(companyId, ct);
            return job is null ? NoContent() : Ok(job);
        }, companyId, ct);

    [HttpGet("sources/{id:guid}/versions/{version:int:min(1)}/pdf")]
    public Task<IActionResult> ReadPdf(Guid id, int version, [FromQuery, Required, StringLength(450)] string companyId,
        CancellationToken ct, [FromQuery] Guid? attemptId = null) =>
        RunAsync(async () => File(await sources.ReadPendingPdfAsync(companyId, id, version, ct, attemptId),
            "application/octet-stream", "source.pdf"), companyId, ct);

    [HttpPost("sources/{id:guid}/versions/{version:int:min(1)}/extraction")]
    [RequestSizeLimit(4 * 1024 * 1024)]
    public Task<IActionResult> Submit(Guid id, int version, [FromQuery, Required, StringLength(450)] string companyId,
        KnowledgeExtractionRequest request, CancellationToken ct) =>
        RunAsync(async () => { await sources.SubmitInternalExtractionAsync(companyId, id, version, request, ct); return NoContent(); }, companyId, ct);

    [HttpGet("changes")]
    public Task<IActionResult> Changes([FromQuery, Required, StringLength(450)] string companyId,
        [FromQuery, Range(0, long.MaxValue)] long after = 0,
        [FromQuery, Range(1, 100)] int take = 20, CancellationToken ct = default) =>
        RunAsync(async () => Ok(await sources.ReadChangesAsync(companyId, after, take, ct)), companyId, ct);

    [HttpGet("sources/{id:guid}/versions/{version:int:min(1)}/published")]
    public Task<IActionResult> Published(Guid id, int version,
        [FromQuery, Required, StringLength(450)] string companyId,
        [FromQuery, Required, StringLength(450)] string projectId, CancellationToken ct) =>
        RunAsync(async () => Ok(await sources.ReadPublishedAsync(companyId, projectId, id, version, ct)), companyId, ct);

    private async Task<IActionResult> RunAsync(Func<Task<IActionResult>> action,
        string? companyId = null, CancellationToken ct = default)
    {
        var expected = options.Value.ApiKey;
        var hasKey = Request.Headers.TryGetValue("X-Internal-Api-Key", out var header);
        if (!hasKey || header.Count != 1 || string.IsNullOrWhiteSpace(expected) ||
            !CryptographicOperations.FixedTimeEquals(SHA256.HashData(Encoding.UTF8.GetBytes(expected)),
                SHA256.HashData(Encoding.UTF8.GetBytes(header.ToString()))))
            return Unauthorized();
        try
        {
            if (companyId is null) return await action();
            await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
            var company = await db.Companies.IgnoreQueryFilters().AsNoTracking()
                .Where(c => c.CompanyId == companyId)
                .Select(c => new { c.CompanyId, c.SuspendedAtUtc }).SingleOrDefaultAsync(ct);
            if (company is null || !string.Equals(company.CompanyId, companyId, StringComparison.Ordinal))
                return NotFound();
            if (company.SuspendedAtUtc is not null)
                return StatusCode(403, new { code = "organization_suspended" });
            var result = await action();
            await tx.CommitAsync(ct);
            return result;
        }
        catch (KnowledgeSourceException ex) { return Problem(statusCode: ex.Status, detail: ex.Message); }
    }
}
