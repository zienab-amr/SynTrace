using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using SynTrace.Domain.Entities.Notifications;

namespace SynTrace.Infrastructure.Persistence.Configurations;

public sealed class PushDeviceConfiguration : IEntityTypeConfiguration<PushDevice>
{
    public void Configure(EntityTypeBuilder<PushDevice> b)
    {
        b.ToTable("PushDevices");
        b.HasKey(x => x.TokenHash);
        b.Property(x => x.TokenHash).HasMaxLength(64).IsUnicode(false).ValueGeneratedNever();
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.EmployeeId).HasMaxLength(450);
        b.Property(x => x.RefreshTokenId).HasMaxLength(450);
        b.Property(x => x.SessionVersion).HasMaxLength(64).IsUnicode(false);
        b.Property(x => x.RegistrationId).HasMaxLength(32).IsUnicode(false);
        b.Property(x => x.Platform).HasMaxLength(16);
        b.HasIndex(x => x.RefreshTokenId);
        b.HasIndex(x => x.EmployeeId);
    }
}
public sealed class PushDeliveryConfiguration : IEntityTypeConfiguration<PushDelivery>
{
    public void Configure(EntityTypeBuilder<PushDelivery> b)
    {
        b.ToTable("PushDeliveries");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).HasMaxLength(64).IsUnicode(false).ValueGeneratedNever();
        b.Property(x => x.NotificationId).HasMaxLength(64).IsUnicode(false);
        b.Property(x => x.TokenHash).HasMaxLength(64).IsUnicode(false);
        b.Property(x => x.RegistrationId).HasMaxLength(32).IsUnicode(false);
        b.Property(x => x.LeaseId).HasMaxLength(32).IsUnicode(false);
        b.Property(x => x.Outcome).HasMaxLength(32);
        b.HasIndex(x => new { x.Outcome, x.NextAttemptAtUtc });
    }
}
