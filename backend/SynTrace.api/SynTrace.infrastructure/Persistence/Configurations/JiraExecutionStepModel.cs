using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using SynTrace.Domain.Entities.Jira;

namespace SynTrace.Infrastructure.Persistence.Configurations;

internal sealed class JiraExecutionStepModel : IEntityTypeConfiguration<JiraExecutionStep>
{
    public void Configure(EntityTypeBuilder<JiraExecutionStep> b)
    {
        b.ToTable("JiraExecutionSteps");
        b.HasKey(x => new { x.PreviewId, x.Revision, x.StepIndex });
        b.Property(x => x.PreviewId).ValueGeneratedNever();
        b.Property(x => x.Operation).HasMaxLength(32);
        b.Property(x => x.State).HasMaxLength(32);
        b.Property(x => x.PlanFingerprint).HasMaxLength(64);
        b.Property(x => x.StepFingerprint).HasMaxLength(64);
        b.Property(x => x.TargetIssueId).HasMaxLength(64);
        b.Property(x => x.TargetIssueKey).HasMaxLength(64);
        b.Property(x => x.ResultIssueId).HasMaxLength(64);
        b.Property(x => x.ResultIssueKey).HasMaxLength(64);
        b.Property(x => x.ResultCommentId).HasMaxLength(64);
        b.HasOne<JiraWritePreviewRevision>().WithMany()
            .HasForeignKey(x => new { x.PreviewId, x.Revision })
            .OnDelete(DeleteBehavior.Cascade);
    }
}
