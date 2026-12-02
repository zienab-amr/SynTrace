namespace SynTrace.Application.Contracts.Assistant;

/// <summary>Returns project scope + verified personal identities; never accepts provider IDs from frontend clients.</summary>
public sealed record AssistantAccessContext(
    AssistantProjectScope Scope, string? JiraAccountId, bool HasAccessibleProjects)
{
    public int HistoryCount { get; init; } = 3;
    // Company publication cursor also invalidates previously authorized knowledge answers.
    public long? KnowledgePublicationRevision { get; init; }
}

public interface IAssistantAccessContextProvider
{
    Task<AssistantAccessContext> GetForCurrentEmployeeAsync(
        string companyId, string employeeId, CancellationToken cancellationToken);
}
