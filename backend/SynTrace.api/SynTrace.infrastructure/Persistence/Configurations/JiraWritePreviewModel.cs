using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using SynTrace.Domain.Entities.Jira;

namespace SynTrace.Infrastructure.Persistence.Configurations;

internal sealed class JiraWritePreviewModel : IEntityTypeConfiguration<JiraWritePreviewRevision>
{
    public void Configure(EntityTypeBuilder<JiraWritePreviewRevision> b)
    {
        b.ToTable("JiraWritePreviewRevisions");
        b.HasKey(x => new { x.PreviewId, x.Revision });
        b.Property(x => x.PreviewId).ValueGeneratedNever();
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.EmployeeId).HasMaxLength(450);
        b.Property(x => x.ProjectId).HasMaxLength(450);
        b.Property(x => x.Status).HasMaxLength(16);
        b.HasIndex(x => x.ExpiresAtUtc);
    }
}
