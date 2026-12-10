using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using SynTrace.Domain.Entities;
using SynTrace.Domain.Entities.Knowledge;

namespace SynTrace.Infrastructure.Persistence.Configurations;

internal sealed class KnowledgeSourceModel : IEntityTypeConfiguration<KnowledgeSource>
{
    public void Configure(EntityTypeBuilder<KnowledgeSource> entity)
    {
        entity.ToTable("KnowledgeSources");
        entity.HasKey(x => x.Id);
        entity.Property(x => x.Id).ValueGeneratedNever();
        entity.Property(x => x.CompanyId).HasMaxLength(450);
        entity.Property(x => x.ClientId).HasMaxLength(450);
        entity.Property(x => x.ProjectId).HasMaxLength(450);
        entity.Property(x => x.CreatedByEmployeeId).HasMaxLength(450);
        entity.Property(x => x.Revision).IsConcurrencyToken();
        entity.HasIndex(x => new { x.CompanyId, x.ProjectId });
        entity.HasIndex(x => new { x.CompanyId, x.ClientId });
        entity.HasOne<Company>().WithMany().HasForeignKey(x => x.CompanyId).OnDelete(DeleteBehavior.NoAction);
        entity.HasOne<Client>().WithMany().HasForeignKey(x => x.ClientId).OnDelete(DeleteBehavior.NoAction);
        entity.HasOne<Project>().WithMany().HasForeignKey(x => x.ProjectId).OnDelete(DeleteBehavior.NoAction);
    }
}

internal sealed class KnowledgeSourceVersionModel : IEntityTypeConfiguration<KnowledgeSourceVersion>
{
    public void Configure(EntityTypeBuilder<KnowledgeSourceVersion> entity)
    {
        entity.ToTable("KnowledgeSourceVersions");
        entity.HasKey(x => new { x.SourceId, x.Number });
        entity.Property(x => x.Title).HasMaxLength(200);
        entity.Property(x => x.FileName).HasMaxLength(200);
        entity.Property(x => x.MediaType).HasMaxLength(60);
        entity.Property(x => x.FailureCode).HasMaxLength(30);
        entity.Property(x => x.CreatedByEmployeeId).HasMaxLength(450);
        entity.Property(x => x.ReviewedByEmployeeId).HasMaxLength(450);
        entity.HasOne<KnowledgeSource>().WithMany().HasForeignKey(x => x.SourceId).OnDelete(DeleteBehavior.Cascade);
    }
}

internal sealed class KnowledgeEvidenceModel : IEntityTypeConfiguration<KnowledgeEvidence>
{
    public void Configure(EntityTypeBuilder<KnowledgeEvidence> entity)
    {
        entity.ToTable("KnowledgeEvidence");
        entity.HasKey(x => x.Id);
        entity.Property(x => x.Id).ValueGeneratedNever();
        entity.Property(x => x.Text).HasMaxLength(2000);
        entity.Property(x => x.Quote).HasMaxLength(4000);
        entity.HasIndex(x => new { x.SourceId, x.Version });
        entity.HasIndex(x => new { x.SourceId, x.Version, x.RequirementIdentityId })
            .IsUnique().HasFilter("[RequirementIdentityId] IS NOT NULL");
        entity.HasOne<KnowledgeSourceVersion>().WithMany(x => x.Evidence)
            .HasForeignKey(x => new { x.SourceId, Number = x.Version }).OnDelete(DeleteBehavior.Cascade);
    }
}

internal sealed class KnowledgePublicationChangeModel : IEntityTypeConfiguration<KnowledgePublicationChange>
{
    public void Configure(EntityTypeBuilder<KnowledgePublicationChange> entity)
    {
        entity.ToTable("KnowledgePublicationChanges");
        entity.HasKey(x => x.Id);
        entity.Property(x => x.CompanyId).HasMaxLength(450);
        entity.Property(x => x.ProjectId).HasMaxLength(450);
        entity.HasIndex(x => new { x.CompanyId, x.Id });
    }
}

internal sealed class RequirementJiraLinkModel : IEntityTypeConfiguration<RequirementJiraLink>
{
    public void Configure(EntityTypeBuilder<RequirementJiraLink> b)
    {
        b.ToTable("RequirementJiraLinks");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).HasMaxLength(64).IsUnicode(false).ValueGeneratedNever();
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.ProjectId).HasMaxLength(450);
        b.Property(x => x.ConnectionId).HasMaxLength(450);
        b.Property(x => x.JiraIssueId).HasMaxLength(450);
        b.Property(x => x.IssueExternalId).HasMaxLength(64);
        b.Property(x => x.CreatedByEmployeeId).HasMaxLength(450);
        b.HasIndex(x => new { x.SourceId, x.RequirementId });
    }
}

internal sealed class RequirementGitHubLinkModel : IEntityTypeConfiguration<RequirementGitHubLink>
{
    public void Configure(EntityTypeBuilder<RequirementGitHubLink> b)
    {
        b.ToTable("RequirementGitHubLinks");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).HasMaxLength(64).IsUnicode(false).ValueGeneratedNever();
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.ProjectId).HasMaxLength(450);
        b.Property(x => x.BindingId).HasMaxLength(64);
        b.Property(x => x.Kind).HasMaxLength(24);
        b.Property(x => x.EntityId).HasMaxLength(128);
        b.Property(x => x.CreatedByEmployeeId).HasMaxLength(450);
        b.HasIndex(x => new { x.SourceId, x.RequirementId });
    }
}

internal sealed class RequirementTestCaseModel : IEntityTypeConfiguration<RequirementTestCase>
{
    public void Configure(EntityTypeBuilder<RequirementTestCase> b)
    {
        b.ToTable("RequirementTestCases");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).ValueGeneratedNever();
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.ProjectId).HasMaxLength(450);
        b.Property(x => x.Title).HasMaxLength(200);
        b.Property(x => x.Steps).HasMaxLength(4000);
        b.Property(x => x.ExpectedResult).HasMaxLength(2000);
        b.Property(x => x.CreatedByEmployeeId).HasMaxLength(450);
        b.HasIndex(x => new { x.SourceId, x.RequirementId });
    }
}

internal sealed class RequirementTestExecutionModel : IEntityTypeConfiguration<RequirementTestExecution>
{
    public void Configure(EntityTypeBuilder<RequirementTestExecution> b)
    {
        b.ToTable("RequirementTestExecutions");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).ValueGeneratedNever();
        b.Property(x => x.Outcome).HasMaxLength(16);
        b.Property(x => x.ObservedResult).HasMaxLength(2000);
        b.Property(x => x.EvidenceNote).HasMaxLength(4000);
        b.Property(x => x.RecordedByEmployeeId).HasMaxLength(450);
        b.HasIndex(x => new { x.TestCaseId, x.Sequence }).IsUnique();
    }
}

internal sealed class RequirementDefectLinkModel : IEntityTypeConfiguration<RequirementDefectLink>
{
    public void Configure(EntityTypeBuilder<RequirementDefectLink> b)
    {
        b.ToTable("RequirementDefectLinks");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).HasMaxLength(64).IsUnicode(false).ValueGeneratedNever();
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.ProjectId).HasMaxLength(450);
        b.Property(x => x.ConnectionId).HasMaxLength(450);
        b.Property(x => x.JiraIssueId).HasMaxLength(450);
        b.Property(x => x.IssueExternalId).HasMaxLength(64);
        b.Property(x => x.CreatedByEmployeeId).HasMaxLength(450);
        b.HasIndex(x => new { x.SourceId, x.RequirementId });
    }
}

internal sealed class RequirementDeliveryDecisionModel : IEntityTypeConfiguration<RequirementDeliveryDecision>
{
    public void Configure(EntityTypeBuilder<RequirementDeliveryDecision> b)
    {
        b.ToTable("RequirementDeliveryDecisions");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).ValueGeneratedNever();
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.ProjectId).HasMaxLength(450);
        b.Property(x => x.Decision).HasMaxLength(16);
        b.Property(x => x.Fingerprint).HasMaxLength(64);
        b.Property(x => x.Note).HasMaxLength(2000);
        b.Property(x => x.ReviewedByEmployeeId).HasMaxLength(450);
        b.HasIndex(x => new { x.SourceId, x.RequirementId, x.Sequence }).IsUnique();
    }
}
