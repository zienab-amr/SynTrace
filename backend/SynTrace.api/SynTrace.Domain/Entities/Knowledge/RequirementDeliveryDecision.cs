namespace SynTrace.Domain.Entities.Knowledge;

// Append-only reviewer attestations, not proof of production deployment.
public sealed class RequirementDeliveryDecision
{
    public Guid Id { get; set; }
    public string CompanyId { get; set; } = null!;
    public string ProjectId { get; set; } = null!;
    public Guid SourceId { get; set; }
    public Guid RequirementId { get; set; }
    public Guid EvidenceId { get; set; }
    public int SourceVersion { get; set; }
    public int Sequence { get; set; }
    public string Decision { get; set; } = null!;
    public string Fingerprint { get; set; } = null!;
    public string Note { get; set; } = null!;
    public string ReviewedByEmployeeId { get; set; } = null!;
    public DateTime ReviewedAtUtc { get; set; }
}
