using SynTrace.Application.Contracts.Assistant;

namespace SynTrace.Application.DTOs.Responses;

public sealed record ConversationSummaryDTO(
    string Id, string Title, DateTime CreatedAt, DateTime UpdatedAt, string? Preview = null)
{
    public DateTimeOffset? PinnedAt { get; init; }
    public bool IsPinned => PinnedAt.HasValue;
}

public sealed record ConversationMessageDTO(
    string Id, string Question, string Answer, string Status,
    IReadOnlyList<AssistantLink> Links, DateTime CreatedAt, long SequenceNumber)
{
    public IReadOnlyList<string> Choices { get; init; } = [];
    public System.Text.Json.JsonElement? Meeting { get; init; }
}

public sealed record AssistantAskResponseDTO(
    string ConversationId, string MessageId, string Status, string Answer,
    IReadOnlyList<AssistantLink> Links, string CorrelationId)
{
    public IReadOnlyList<string> Choices { get; init; } = [];
    public System.Text.Json.JsonElement? Meeting { get; init; }
}

public sealed record AssistantCancellationResponseDTO(
    string ConversationId, string MessageId, string? ClientMessageId,
    string Status, bool AiCancellationAcknowledged);
