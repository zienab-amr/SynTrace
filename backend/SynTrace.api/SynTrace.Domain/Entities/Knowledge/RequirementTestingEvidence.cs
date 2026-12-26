namespace SynTrace.Domain.Entities.Knowledge;

// Test definitions and manually reported executions are immutable evidence.
// A reported pass is not an independently verified automated test result.
public sealed class RequirementTestCase
{
    public Guid Id { get; set; }
    public string CompanyId { get; set; } = null!;
    public string ProjectId { get; set; } = null!;
    public Guid SourceId { get; set; }
    public Guid RequirementId { get; set; }
    public Guid EvidenceId { get; set; }
    public int SourceVersion { get; set; }
    public string Title { get; set; } = null!;
    public string Steps { get; set; } = null!;
    public string ExpectedResult { get; set; } = null!;
    public string CreatedByEmployeeId { get; set; } = null!;
    public DateTime CreatedAtUtc { get; set; }
}

public sealed class RequirementTestExecution
{
    public Guid Id { get; set; }
    public Guid TestCaseId { get; set; }
    public int Sequence { get; set; }
    public string Outcome { get; set; } = null!;
    public string ObservedResult { get; set; } = null!;
    public string EvidenceNote { get; set; } = null!;
    public string RecordedByEmployeeId { get; set; } = null!;
    public DateTime RecordedAtUtc { get; set; }
}
