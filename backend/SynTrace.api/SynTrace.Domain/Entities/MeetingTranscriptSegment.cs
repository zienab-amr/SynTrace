namespace SynTrace.Domain.Entities;

// Represents finalized speech only. Partial hypotheses are ephemeral.
public sealed class MeetingTranscriptSegment : ITenantOwned
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string CompanyId { get; set; } = null!;
    public Guid MeetingRoomId { get; set; }
    public Guid ParticipantId { get; set; }
    public string SourceSegmentId { get; set; } = null!;
    public long SequenceNumber { get; set; }
    public long StartOffsetMs { get; set; }
    public long EndOffsetMs { get; set; }
    public string Text { get; set; } = null!;
    public string? Language { get; set; }
    public DateTime ReceivedAtUtc { get; set; } = DateTime.UtcNow;
}
