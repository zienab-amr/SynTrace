using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class JiraPreviewConfirmationRequest
{
    [Range(1, 20)] public int ExpectedRevision { get; set; }
    [Required, StringLength(4096)] public string ReviewToken { get; set; } = "";
    public bool Confirmed { get; set; }
    // Required only for bulk/destructive reviews; must match the server challenge exactly.
    [StringLength(128)] public string? ExplicitConfirmationText { get; set; }
    [MaxLength(20)] public IReadOnlyList<JiraPreviewActionChoice> Choices { get; set; } = [];
}
