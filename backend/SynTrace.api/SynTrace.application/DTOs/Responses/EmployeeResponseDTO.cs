using System.Text.Json.Serialization;

namespace SynTrace.Application.DTOs.Responses;

public sealed record EmployeeResponseDTO(
    string Id, string FirstName, string LastName, string? Email,
    string? PhoneNumber, string CompanyId, IReadOnlyList<EmployeeRoleResponseDTO> Roles)
{
    // Self-profile responses include the authenticated employee's current company name.
    // Keep other employee response contracts unchanged.
    [JsonPropertyName("companyName")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? CompanyName { get; init; }
}

public sealed record EmployeeRoleResponseDTO(string Id, string? Name);

public sealed record EmployeeRoleSetResponseDTO(
    string EmployeeId, IReadOnlyList<EmployeeRoleResponseDTO> Roles, string Revision);
