using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class PlatformOrganizationQuery
{
    [Range(0, int.MaxValue - 100)] public int Offset { get; set; }
    [Range(1, 100)] public int Limit { get; set; } = 30;
    [StringLength(200)] public string? Search { get; set; }
    [StringLength(16)] public string? Status { get; set; }
}
public sealed record SetOrganizationStatusRequest(
    [property: Required, StringLength(16)] string Status,
    [property: Required, StringLength(64)] string Revision,
    [property: Required, StringLength(450)] string ConfirmCompanyId,
    [property: Required, StringLength(500)] string Reason);
