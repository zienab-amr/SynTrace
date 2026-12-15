using SynTrace.Domain.Enums;

namespace SynTrace.Domain.Entities;

public sealed class MeetingParticipant : ITenantOwned
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string CompanyId { get; set; } = null!;
    public Guid MeetingRoomId { get; set; }
    public MeetingParticipantKind Kind { get; set; }
    public string? EmployeeId { get; set; }
    public Guid? InvitationId { get; set; }
    public string? GuestSessionTokenHash { get; set; }
    public DateTime? GuestSessionExpiresAtUtc { get; set; }
    // Assigned by SynTrace, never accepted from a client as authorization.
    public string MediaIdentity { get; set; } = null!;
    public string DisplayName { get; set; } = null!;
    public DateTime CreatedAtUtc { get; set; } = DateTime.UtcNow;
    public DateTime? FirstJoinedAtUtc { get; set; }
    public DateTime? LastLeftAtUtc { get; set; }
    public DateTime? RemovedAtUtc { get; set; }
    public DateTime? MediaRevocationConfirmedAtUtc { get; set; }
    public DateTime? TranscriptionConsentAtUtc { get; set; }
    public DateTime? TranscriptionConsentWithdrawnAtUtc { get; set; }
    public byte[] RowVersion { get; set; } = [];
}
