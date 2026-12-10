using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using SynTrace.Domain.Entities;

namespace SynTrace.Infrastructure.Persistence.Configurations;

public sealed class MeetingRoomConfiguration : IEntityTypeConfiguration<MeetingRoom>
{
    public void Configure(EntityTypeBuilder<MeetingRoom> entity)
    {
        entity.ToTable("MeetingRooms", table =>
        {
            table.HasCheckConstraint("CK_MeetingRooms_Sequence", "[NextTranscriptSequence] >= 1");
            table.HasCheckConstraint("CK_MeetingRooms_Status", "[Status] BETWEEN 0 AND 6 AND [ProcessingStatus] BETWEEN 0 AND 4");
        });
        entity.HasKey(x => x.Id);
        entity.Property(x => x.CompanyId).HasMaxLength(450).IsRequired();
        entity.Property(x => x.ProjectId).HasMaxLength(450).IsRequired();
        entity.Property(x => x.HostEmployeeId).HasMaxLength(450).IsRequired();
        entity.Property(x => x.Title).HasMaxLength(200).IsRequired();
        entity.Property(x => x.MediaRoomName).HasMaxLength(200).IsRequired();
        entity.Property(x => x.MediaRoomSid).HasMaxLength(200);
        entity.Property(x => x.AiSessionId).HasMaxLength(200);
        entity.Property(x => x.AiAnalysisError).HasMaxLength(200);
        entity.Property(x => x.AiOperationKind).HasMaxLength(32);
        entity.Property(x => x.AiOperationStage).HasMaxLength(16);
        entity.Property(x => x.AnalysisSourceId).HasMaxLength(200);
        entity.Property(x => x.RowVersion).IsRowVersion().IsRequired();
        entity.HasAlternateKey(x => new { x.CompanyId, x.Id });
        entity.HasIndex(x => x.ProjectId);
        entity.HasIndex(x => x.MediaRoomName).IsUnique();
        entity.HasIndex(x => new { x.CompanyId, x.CreatedAtUtc });
        entity.HasOne<Project>().WithMany()
            .HasForeignKey(x => x.ProjectId)
            .OnDelete(DeleteBehavior.NoAction).IsRequired();
        entity.HasOne<Company>().WithMany()
            .HasForeignKey(x => x.CompanyId)
            .OnDelete(DeleteBehavior.NoAction).IsRequired();
    }
}

public sealed class MeetingInvitationConfiguration : IEntityTypeConfiguration<MeetingInvitation>
{
    public void Configure(EntityTypeBuilder<MeetingInvitation> entity)
    {
        entity.ToTable("MeetingInvitations", table =>
        {
            table.HasCheckConstraint("CK_MeetingInvitations_Usage", "[MaxUses] > 0 AND [UseCount] >= 0 AND [UseCount] <= [MaxUses]");
            table.HasCheckConstraint("CK_MeetingInvitations_Expiry", "[ExpiresAtUtc] > [CreatedAtUtc]");
        });
        entity.HasKey(x => x.Id);
        entity.Property(x => x.CompanyId).HasMaxLength(450).IsRequired();
        entity.Property(x => x.CreatedByEmployeeId).HasMaxLength(450).IsRequired();
        entity.Property(x => x.TokenHash).HasMaxLength(64).IsRequired();
        entity.Property(x => x.RowVersion).IsRowVersion().IsRequired();
        entity.HasAlternateKey(x => new { x.CompanyId, x.MeetingRoomId, x.Id });
        entity.HasIndex(x => x.TokenHash).IsUnique();
        entity.HasOne<MeetingRoom>().WithMany()
            .HasForeignKey(x => new { x.CompanyId, x.MeetingRoomId })
            .HasPrincipalKey(x => new { x.CompanyId, x.Id })
            .OnDelete(DeleteBehavior.Cascade).IsRequired();
    }
}

public sealed class MeetingParticipantConfiguration : IEntityTypeConfiguration<MeetingParticipant>
{
    public void Configure(EntityTypeBuilder<MeetingParticipant> entity)
    {
        entity.ToTable("MeetingParticipants", table =>
        {
            table.HasCheckConstraint("CK_MeetingParticipants_Kind", "([Kind] = 0 AND [EmployeeId] IS NOT NULL AND [InvitationId] IS NULL) OR ([Kind] = 1 AND [EmployeeId] IS NULL AND [InvitationId] IS NOT NULL) OR ([Kind] = 2 AND [EmployeeId] IS NULL AND [InvitationId] IS NULL)");
        });
        entity.HasKey(x => x.Id);
        entity.Property(x => x.CompanyId).HasMaxLength(450).IsRequired();
        entity.Property(x => x.EmployeeId).HasMaxLength(450);
        entity.Property(x => x.GuestSessionTokenHash).HasMaxLength(64);
        entity.HasIndex(x => x.GuestSessionTokenHash).IsUnique().HasFilter("[GuestSessionTokenHash] IS NOT NULL");
        entity.Property(x => x.MediaIdentity).HasMaxLength(200).IsRequired();
        entity.Property(x => x.DisplayName).HasMaxLength(200).IsRequired();
        entity.Property(x => x.RowVersion).IsRowVersion().IsRequired();
        entity.HasAlternateKey(x => new { x.CompanyId, x.MeetingRoomId, x.Id });
        entity.HasIndex(x => new { x.MeetingRoomId, x.MediaIdentity }).IsUnique();
        entity.HasIndex(x => new { x.MeetingRoomId, x.EmployeeId }).IsUnique().HasFilter("[EmployeeId] IS NOT NULL");
        entity.HasIndex(x => new { x.CompanyId, x.MeetingRoomId, x.InvitationId });
        entity.HasOne<MeetingRoom>().WithMany()
            .HasForeignKey(x => new { x.CompanyId, x.MeetingRoomId })
            .HasPrincipalKey(x => new { x.CompanyId, x.Id })
            .OnDelete(DeleteBehavior.Cascade).IsRequired();
        entity.HasOne<MeetingInvitation>().WithMany()
            .HasForeignKey(x => new { x.CompanyId, x.MeetingRoomId, x.InvitationId })
            .HasPrincipalKey(x => new { x.CompanyId, x.MeetingRoomId, x.Id })
            .OnDelete(DeleteBehavior.NoAction).IsRequired(false);
    }
}

public sealed class MeetingTranscriptSegmentConfiguration : IEntityTypeConfiguration<MeetingTranscriptSegment>
{
    public void Configure(EntityTypeBuilder<MeetingTranscriptSegment> entity)
    {
        entity.ToTable("MeetingTranscriptSegments", table =>
        {
            table.HasCheckConstraint("CK_MeetingTranscriptSegments_Sequence", "[SequenceNumber] >= 1");
            table.HasCheckConstraint("CK_MeetingTranscriptSegments_Offsets", "[StartOffsetMs] >= 0 AND [EndOffsetMs] >= [StartOffsetMs]");
        });
        entity.HasKey(x => x.Id);
        entity.Property(x => x.CompanyId).HasMaxLength(450).IsRequired();
        entity.Property(x => x.SourceSegmentId).HasMaxLength(200).IsRequired();
        entity.Property(x => x.Text).HasMaxLength(4000).IsRequired();
        entity.Property(x => x.Language).HasMaxLength(32);
        entity.HasIndex(x => new { x.MeetingRoomId, x.SequenceNumber }).IsUnique();
        entity.HasIndex(x => new { x.MeetingRoomId, x.ParticipantId, x.SourceSegmentId }).IsUnique();
        entity.HasIndex(x => new { x.CompanyId, x.MeetingRoomId, x.ParticipantId });
        entity.HasOne<MeetingParticipant>().WithMany()
            .HasForeignKey(x => new { x.CompanyId, x.MeetingRoomId, x.ParticipantId })
            .HasPrincipalKey(x => new { x.CompanyId, x.MeetingRoomId, x.Id })
            .OnDelete(DeleteBehavior.Cascade).IsRequired();
    }
}

