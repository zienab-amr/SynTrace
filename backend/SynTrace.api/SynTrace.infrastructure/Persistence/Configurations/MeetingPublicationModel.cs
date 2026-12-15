using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using SynTrace.Domain.Entities.Jira;

namespace SynTrace.Infrastructure.Persistence.Configurations;

internal sealed class MeetingPublicationModel : IEntityTypeConfiguration<MeetingPublication>
{
    public void Configure(EntityTypeBuilder<MeetingPublication> b)
    {
        b.ToTable("MeetingPublications");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).ValueGeneratedNever();
        b.Property(x => x.LogicalKey).HasMaxLength(64);
        b.Property(x => x.RequestKey).HasMaxLength(64);
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.EmployeeId).HasMaxLength(450);
        b.Property(x => x.MeetingId).HasMaxLength(200);
        b.Property(x => x.DraftId).HasMaxLength(200);
        b.Property(x => x.ItemId).HasMaxLength(200);
        b.Property(x => x.MeetingProject).HasMaxLength(450);
        b.Property(x => x.JiraProjectId).HasMaxLength(64);
        b.Property(x => x.JiraProjectKey).HasMaxLength(100);
        b.Property(x => x.ConnectionId).HasMaxLength(450);
        b.Property(x => x.CloudId).HasMaxLength(450);
        b.Property(x => x.JiraAccountId).HasMaxLength(450);
        b.Property(x => x.PayloadFingerprint).HasMaxLength(64);
        b.Property(x => x.ParentIssueTypeId).HasMaxLength(64);
        b.Property(x => x.SubtaskIssueTypeId).HasMaxLength(64);
        b.Property(x => x.State).HasMaxLength(32);
        b.HasIndex(x => x.LogicalKey).IsUnique();
        b.HasIndex(x => x.RequestKey).IsUnique();

    }
}

internal sealed class MeetingPublicationStepModel : IEntityTypeConfiguration<MeetingPublicationStep>
{
    public void Configure(EntityTypeBuilder<MeetingPublicationStep> b)
    {
        b.ToTable("MeetingPublicationSteps");
        b.HasKey(x => new { x.PublicationId, x.StepIndex });
        b.Property(x => x.PublicationId).ValueGeneratedNever();
        b.Property(x => x.Operation).HasMaxLength(32);
        b.Property(x => x.StepFingerprint).HasMaxLength(64);
        b.Property(x => x.CorrelationMarker).HasMaxLength(100);
        b.Property(x => x.State).HasMaxLength(32);
        b.Property(x => x.ResultIssueId).HasMaxLength(64);
        b.Property(x => x.ResultIssueKey).HasMaxLength(64);

        b.HasOne<MeetingPublication>().WithMany().HasForeignKey(x => x.PublicationId)
            .OnDelete(DeleteBehavior.Cascade);
    }
}
