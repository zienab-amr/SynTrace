using System.ComponentModel.DataAnnotations;

namespace SynTrace.Application.DTOs.Requests;

public sealed class ReplaceEmployeeRoleSetRequest
{
    [Required]
    public IReadOnlyList<string> RoleIds { get; init; } = null!;

    [Required, StringLength(64, MinimumLength = 64)]
    public string Revision { get; init; } = null!;
}
