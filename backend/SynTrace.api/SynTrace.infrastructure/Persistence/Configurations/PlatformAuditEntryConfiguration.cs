using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using SynTrace.Domain.Entities.Audit;

namespace SynTrace.Infrastructure.Persistence.Configurations;

public sealed class PlatformAuditEntryConfiguration : IEntityTypeConfiguration<PlatformAuditEntry>
{
    public void Configure(EntityTypeBuilder<PlatformAuditEntry> b)
    {
        b.ToTable("PlatformAuditEntries");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).ValueGeneratedNever();
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.OperatorId).HasMaxLength(64);
        b.Property(x => x.Operation).HasMaxLength(32);
        b.Property(x => x.Reason).HasMaxLength(500);
        b.HasIndex(x => x.OccurredAtUtc);
    }
}
