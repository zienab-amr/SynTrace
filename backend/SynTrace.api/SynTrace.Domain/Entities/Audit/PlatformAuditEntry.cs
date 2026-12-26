namespace SynTrace.Domain.Entities.Audit;

public sealed class PlatformAuditEntry
{
    public Guid Id { get; set; }
    public string CompanyId { get; set; } = null!;
    public string OperatorId { get; set; } = null!;
    public string Operation { get; set; } = null!;
    public string Reason { get; set; } = null!;
    public DateTimeOffset OccurredAtUtc { get; set; }
}
