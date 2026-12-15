using System.Text.Json;
using SynTrace.Application.Messaging;
using SynTrace.Contracts.IntegrationEvents.Jira;
using SynTrace.Contracts.Serialization;

namespace SynTrace.Infrastructure.Messaging.RabbitMQ.Publishing;

public sealed class CompanyLifecycleEvents(IJiraEventPublisher publisher)
{
    public Task PublishDeletedAsync(string companyId, string correlationId, CancellationToken ct)
    {
        ValidateCompanyId(companyId);
        return publisher.PublishAsync(new CanonicalJiraEvent
        {
            EventId = Guid.NewGuid().ToString("N"),
            EventType = JiraEventType.CompanyDeleted,
            SourceEventName = "syntrace:company_deleted",
            CompanyId = companyId,
            CorrelationId = correlationId,
            ReceivedAtUtc = DateTimeOffset.UtcNow,
            Payload = JsonSerializer.SerializeToElement(new { }, JiraEventContractJson.Options)
        }, ct);
    }

    // Only call with a successful, complete SQL read (never a page or a fallback).
    public Task PublishSnapshotAsync(string[] companyIds, DateTimeOffset generatedAtUtc, CancellationToken ct)
    {
        ArgumentNullException.ThrowIfNull(companyIds);
        foreach (var companyId in companyIds)
            ValidateCompanyId(companyId);

        return publisher.PublishAsync(new CanonicalJiraEvent
        {
            EventId = Guid.NewGuid().ToString("N"),
            EventType = JiraEventType.CompaniesSnapshot,
            SourceEventName = "syntrace:companies_snapshot",
            CompanyId = "*",
            CorrelationId = Guid.NewGuid().ToString("N"),
            ReceivedAtUtc = DateTimeOffset.UtcNow,
            Payload = JsonSerializer.SerializeToElement(new
            {
                companyIds, complete = true, generatedAtUtc
            }, JiraEventContractJson.Options)
        }, ct);
    }

    private static void ValidateCompanyId(string companyId)
    {
        if (string.IsNullOrWhiteSpace(companyId) || companyId == "*" || companyId != companyId.Trim())
            throw new InvalidOperationException("Invalid company ID for lifecycle publication.");
    }
}
