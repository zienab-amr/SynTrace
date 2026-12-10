using System.Data;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using SynTrace.Application.DTOs.Responses;
using SynTrace.Application.Exceptions;

namespace SynTrace.Infrastructure.Services.Knowledge;

public sealed partial class RequirementTraceabilityReadService
{
    public async Task<RequirementGitHubCandidatesPageDTO> ListGitHubCandidatesAsync(string projectId,
        Guid requirementId, string kind, int offset, int limit, CancellationToken ct)
    {
        if (kind is not ("commit" or "pull_request" or "file") ||
            offset < 0 || offset > int.MaxValue - 100 || limit is < 1 or > 100)
            throw new RequestFailureException(400, "Invalid GitHub candidate filter.");
        await using var tx = await db.Database.BeginTransactionAsync(IsolationLevel.Serializable, ct);
        var s = await ReadGitHubScopeAsync(projectId, requirementId, false, ct);
        if (kind == "file" ? !s.ReadCode : !s.ReadActivity)
            throw new RequestFailureException(403, "GitHub item access is restricted.");
        var query = GitHubItems(s).Where(g => g.Item.Kind == kind);
        var total = await query.CountAsync(ct);
        var rows = await query.OrderByDescending(g => g.Item.UpdatedAtUtc)
            .ThenBy(g => g.Item.BindingId).ThenBy(g => g.Item.EntityId)
            .Skip(offset).Take(limit).ToListAsync(ct);
        var items = rows.Select(g =>
        {
            using var json = JsonDocument.Parse(g.Item.PayloadJson);
            var data = json.RootElement;
            var field = kind == "commit" ? "message" : kind == "file" ? "path" : "title";
            var label = data.TryGetProperty(field, out var v) && v.ValueKind == JsonValueKind.String
                ? v.GetString() : null;
            if (label is { Length: > 500 }) label = label[..500];
            return new RequirementGitHubCandidateDTO(g.Binding.Id, g.Binding.FullName,
                g.Item.Kind, g.Item.EntityId, g.Item.SourceVersion, label);
        }).ToArray();
        await tx.CommitAsync(ct);
        var next = offset + items.Length;
        return new(s.Requirement.EvidenceId, items, offset, limit, total,
            items.Length > 0 && next < total ? next : null);
    }
}
