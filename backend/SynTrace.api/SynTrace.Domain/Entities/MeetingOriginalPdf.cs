namespace SynTrace.Domain.Entities;

public sealed class MeetingOriginalPdf : ITenantOwned
{
    public Guid SourceId { get; set; }
    public string CompanyId { get; set; } = null!;
    public string ProjectKey { get; set; } = null!;
    public byte[] Content { get; set; } = null!;
    public DateTimeOffset UploadedAt { get; set; } = DateTimeOffset.UtcNow;
}
