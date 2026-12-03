using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using SynTrace.Domain.Entities.Notifications;

namespace SynTrace.Infrastructure.Persistence.Configurations;

public sealed class EmployeeNotificationConfiguration : IEntityTypeConfiguration<EmployeeNotification>
{
    public void Configure(EntityTypeBuilder<EmployeeNotification> b)
    {
        b.ToTable("EmployeeNotifications");
        b.HasKey(x => x.Id);
        b.Property(x => x.Id).HasMaxLength(64).IsUnicode(false).ValueGeneratedNever();
        b.Property(x => x.CompanyId).HasMaxLength(450);
        b.Property(x => x.EmployeeId).HasMaxLength(450);
        b.Property(x => x.Source).HasMaxLength(16);
        b.Property(x => x.EventType).HasMaxLength(64);
        b.Property(x => x.Title).HasMaxLength(200);
        b.Property(x => x.Description).HasMaxLength(500);
        b.Property(x => x.ProjectId).HasMaxLength(450);
        b.Property(x => x.ResourceId).HasMaxLength(450);
        b.Property(x => x.JiraConnectionId).HasMaxLength(450);
        b.Property(x => x.JiraProjectExternalId).HasMaxLength(128);
        b.Property(x => x.GitHubBindingId).HasMaxLength(450);
        b.HasIndex(x => new { x.EmployeeId, x.CreatedAtUtc });
    }
}
public sealed class NotificationPreferenceConfiguration : IEntityTypeConfiguration<NotificationPreference>
{
    public void Configure(EntityTypeBuilder<NotificationPreference> b)
    {
        b.ToTable("NotificationPreferences");
        b.HasKey(x => x.EmployeeId);
        b.Property(x => x.EmployeeId).HasMaxLength(450).ValueGeneratedNever();
        b.Property(x => x.CompanyId).HasMaxLength(450);
    }
}
