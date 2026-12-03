namespace SynTrace.Application.DTOs.Responses;

public sealed record PlatformOrganizationDTO(string CompanyId, string CompanyName,
    string Status, DateTimeOffset? SuspendedAtUtc, string Revision, int EmployeeCount,
    int ProjectCount, bool JiraConnected, bool GitHubConnected, string? JiraSyncStatus);
public sealed record PlatformOrganizationPageDTO(IReadOnlyList<PlatformOrganizationDTO> Items,
    int Offset, int Limit, int TotalCount, int? NextOffset);
public sealed record PlatformAuditDTO(Guid Id, string CompanyId, string OperatorId,
    string Operation, string Reason, DateTimeOffset OccurredAtUtc);
