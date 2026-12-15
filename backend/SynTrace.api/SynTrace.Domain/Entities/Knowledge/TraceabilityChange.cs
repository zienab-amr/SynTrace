namespace SynTrace.Domain.Entities.Knowledge;

// Durable SQL invalidation, not an assertion about current delivery or an
// event payload containing source text. Null identifiers widen the scope.
public sealed class TraceabilityChange
{
    public long Id { get; set; }
    public string CompanyId { get; set; } = string.Empty;
    public string? ProjectId { get; set; }
    public Guid? SourceId { get; set; }
    public Guid? RequirementId { get; set; }
    public DateTime CreatedAtUtc { get; set; }
}
