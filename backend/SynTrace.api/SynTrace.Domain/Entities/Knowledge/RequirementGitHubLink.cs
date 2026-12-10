namespace SynTrace.Domain.Entities.Knowledge;

// Explicit confirmation of one synchronized GitHub item revision.
public sealed class RequirementGitHubLink
{
    public string Id { get; set; } = null!;
    public string CompanyId { get; set; } = null!;
    public string ProjectId { get; set; } = null!;
    public Guid SourceId { get; set; }
    public Guid RequirementId { get; set; }
    public Guid EvidenceId { get; set; }
    public int SourceVersion { get; set; }
    public string BindingId { get; set; } = null!;
    public long RepositoryId { get; set; }
    public string Kind { get; set; } = null!;
    public string EntityId { get; set; } = null!;
    public long GitHubSourceVersion { get; set; }
    public string CreatedByEmployeeId { get; set; } = null!;
    public DateTime CreatedAtUtc { get; set; }
}
