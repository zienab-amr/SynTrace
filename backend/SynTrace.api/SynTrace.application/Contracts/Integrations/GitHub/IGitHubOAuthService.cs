using SynTrace.Domain.Enums;
using SynTrace.Application.DTOs.Responses;
namespace SynTrace.Application.Contracts.Integrations.GitHub;

public enum GitHubConnectMode
{
    InstallCompany,
    ExistingCompanyInstallation,
    EmployeeIdentity
}

public sealed record GitHubConnectResponse(string Url);
public sealed record GitHubCallbackResponse(string Status, string? CompletionId, ClientPlatform Platform = ClientPlatform.Flutter);
public sealed record GitHubInstallationOption(long InstallationId, long AccountId, string AccountLogin, string AccountType, int? RepositoryCount);
public sealed record GitHubPendingConnection(string Kind, string GitHubLogin, IReadOnlyList<GitHubInstallationOption> Installations);
public sealed record GitHubRepositoryOption(long RepositoryId, string Owner, string Name, string FullName, string? DefaultBranch, bool IsPrivate);
public sealed record GitHubCompanyStatus(bool Connected, long? InstallationId, string? AccountLogin, bool Suspended)
{
    public string? CleanupStatus { get; init; }
}
public sealed record GitHubEmployeeStatus(bool Connected, long? GitHubUserId, string? GitHubLogin);
public sealed record GitHubProjectStatus(string ProjectId, string? BindingId, long? RepositoryId, string? FullName, string? DefaultBranch, string SyncStatus, DateTime? LastSuccessAtUtc)
{
    public string? CleanupStatus { get; init; }
}

public interface IGitHubOAuthService
{
    Task<GitHubConnectResponse> StartAsync(GitHubConnectMode mode, CancellationToken cancellationToken, ClientPlatform platform = ClientPlatform.Flutter);
    Task<GitHubCallbackResponse> CallbackAsync(string state, string? code, string? setupAction, CancellationToken cancellationToken);
    Task<GitHubPendingConnection> PendingAsync(string completionId, CancellationToken cancellationToken);
    Task<PersonalLinkOutcome> CompleteAsync(string completionId, long? installationId, CancellationToken cancellationToken, bool linkPersonalAccount = false);
    Task<GitHubCompanyStatus> CompanyStatusAsync(CancellationToken cancellationToken);
    Task<GitHubEmployeeStatus> EmployeeStatusAsync(CancellationToken cancellationToken);
    Task DisconnectCompanyAsync(CancellationToken cancellationToken);
    Task DisconnectEmployeeAsync(CancellationToken cancellationToken);
    Task<IReadOnlyList<GitHubRepositoryOption>> RepositoriesAsync(CancellationToken cancellationToken);
    Task<GitHubProjectStatus> ProjectStatusAsync(string projectId, CancellationToken cancellationToken);
    Task<GitHubProjectStatus> MapRepositoryAsync(string projectId, long repositoryId, CancellationToken cancellationToken);
    Task RequestProjectSyncAsync(string projectId, CancellationToken cancellationToken);
    Task UnmapRepositoryAsync(string projectId, CancellationToken cancellationToken);
}

public sealed class GitHubIntegrationException(string message, int statusCode) : Exception(message)
{
    public int StatusCode { get; } = statusCode;
}
