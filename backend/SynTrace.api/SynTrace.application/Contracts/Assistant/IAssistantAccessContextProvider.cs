namespace SynTrace.Application.Contracts.Assistant;

/// <summary>Returns project scope + verified personal identities; never accepts provider IDs from frontend clients.</summary>
public sealed record AssistantAccessContext(
    AssistantProjectScope Scope, string? JiraAccountId, bool HasAccessibleProjects)
{
    public Guid? OrganizationLifecycleRevision { get; init; }
    public int HistoryCount { get; init; } = 3;
    // Company publication cursor also invalidates previously authorized knowledge answers.
    public long? KnowledgePublicationRevision { get; init; }
    // Conservative fence for live SQL traceability answers and history.
    public long? TraceabilityRevision { get; init; }
}

public interface IAssistantAccessContextProvider
{
    Task<AssistantAccessContext> GetForCurrentEmployeeAsync(
        string companyId, string employeeId, CancellationToken cancellationToken);

    // Only call inside the already revalidated answer-persistence transaction.
    Task<AssistantAnswer> ResolveCitationsAsync(string companyId, AssistantProjectScope scope,
        AssistantAnswer answer, CancellationToken cancellationToken);

    // Revalidate the authenticated caller's current SQL authority and persist the
    // result in the same short transaction. The callback is never invoked on mismatch.
    // Do not hold this transaction open during the remote AI request.
    Task<bool> CommitIfCurrentAsync(string companyId, string employeeId,
        string expectedFingerprint, Func<CancellationToken, Task> persist,
        CancellationToken cancellationToken);
}
