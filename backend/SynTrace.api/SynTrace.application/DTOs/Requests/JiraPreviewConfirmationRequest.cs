using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class JiraPreviewConfirmationRequest
{
    [Range(1, 20)] public int ExpectedRevision { get; set; }
    [Required, StringLength(4096)] public string ReviewToken { get; set; } = "";
    public bool Confirmed { get; set; }
    [MaxLength(20)] public IReadOnlyList<JiraPreviewActionChoice> Choices { get; set; } = [];
}
