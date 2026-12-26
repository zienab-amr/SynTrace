namespace SynTrace.Domain.Entities;

public sealed class MeetingInvitation : ITenantOwned
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string CompanyId { get; set; } = null!;
    public Guid MeetingRoomId { get; set; }
    public string CreatedByEmployeeId { get; set; } = null!;
    // Persist only a cryptographic digest, never the plaintext bearer invitation.
    public string TokenHash { get; set; } = null!;
    public DateTime CreatedAtUtc { get; set; } = DateTime.UtcNow;
    public DateTime ExpiresAtUtc { get; set; }
    public DateTime? RevokedAtUtc { get; set; }
    public int MaxUses { get; set; } = 1;
    public int UseCount { get; set; }
    public byte[] RowVersion { get; set; } = [];
}
