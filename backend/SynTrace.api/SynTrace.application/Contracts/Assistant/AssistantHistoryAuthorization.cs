using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;
using SynTrace.Domain.Entities;

namespace SynTrace.Application.Contracts.Assistant;

// No trusted per-answer source manifest is available from the current AI contract.
// Persist the entire authorized context fingerprint with citations instead. Equality
// is intentionally conservative: any change hides the entire historical turn.
public static class AssistantHistoryAuthorization
{
    public const string RestrictedText = "Content is unavailable under your current permissions.";

    public sealed record BackgroundTurn(string AuthorizationFingerprint, DateTime DeadlineUtc,
        long? EditedSequenceNumber);

    private sealed record StoredTurn(int Version, string AuthorizationFingerprint,
        IReadOnlyList<AssistantLink> Links)
    {
        [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public DateTime? BackgroundDeadlineUtc { get; init; }
        public long? EditedSequenceNumber { get; init; }
        public IReadOnlyList<string>? Choices { get; init; }
        public JsonElement? Meeting { get; init; }
    }

    public static string StoreBackground(string fingerprint, DateTime deadlineUtc, long? editedSequenceNumber) =>
        JsonSerializer.Serialize(new StoredTurn(1, fingerprint, [])
        {
            BackgroundDeadlineUtc = deadlineUtc, EditedSequenceNumber = editedSequenceNumber
        });

    public static BackgroundTurn? ReadBackground(string? metadata)
    {
        if (string.IsNullOrWhiteSpace(metadata)) return null;
        try
        {
            var stored = JsonSerializer.Deserialize<StoredTurn>(metadata);
            return stored is { Version: 1, BackgroundDeadlineUtc: { } deadline } &&
                !string.IsNullOrWhiteSpace(stored.AuthorizationFingerprint)
                ? new(stored.AuthorizationFingerprint, deadline, stored.EditedSequenceNumber) : null;
        }
        catch (JsonException) { return null; }
    }

    public static string StoreAnswer(string fingerprint, AssistantAnswer answer) =>
        JsonSerializer.Serialize(new StoredTurn(1, fingerprint, answer.Links ?? [])
        {
            Choices = answer.Choices, Meeting = answer.Meeting
        });

    public static (IReadOnlyList<string> Choices, JsonElement? Meeting) ReadAnswerExtras(
        string? metadata, string? fingerprint)
    {
        if (!TryRead(metadata, fingerprint, out _)) return ([], null);
        var stored = JsonSerializer.Deserialize<StoredTurn>(metadata!);
        return (stored?.Choices ?? [], stored?.Meeting);
    }

    public static string? Fingerprint(AssistantAccessContext access)
    {
        if (!access.HasAccessibleProjects ||
            access.Scope.FeatureAuthorization is not { ContractVersion: 1 } authorization ||
            access.KnowledgePublicationRevision is null)
            return null;

        // Scope lists are produced by the backend in deterministic order. A change
        // in ordering can only cause extra redaction, never broaden access.
        return Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            Version = 1,
            access.Scope,
            access.JiraAccountId,
            access.KnowledgePublicationRevision,
            access.OrganizationLifecycleRevision,
            access.TraceabilityRevision
        })));
    }

    public static string Store(string fingerprint, IReadOnlyList<AssistantLink> links) =>
        JsonSerializer.Serialize(new StoredTurn(1, fingerprint, links));

    public static bool TryRead(string? metadata, string? fingerprint,
        out IReadOnlyList<AssistantLink> links)
    {
        links = [];
        if (string.IsNullOrWhiteSpace(metadata) || string.IsNullOrWhiteSpace(fingerprint))
            return false;

        try
        {
            // Legacy arrays, malformed JSON and missing provenance are never trusted.
            var stored = JsonSerializer.Deserialize<StoredTurn>(metadata);
            if (stored is not { Version: 1 } ||
                !string.Equals(stored.AuthorizationFingerprint, fingerprint, StringComparison.Ordinal) ||
                stored.Links is null)
                return false;
            // Existing authorized v1 history stays readable, but never expose
            // unsafe legacy URL schemes or credential-bearing destinations.
            links = stored.Links.Where(l => l is not null &&
                Uri.TryCreate(l.Url, UriKind.Absolute, out var uri) &&
                uri.Scheme == Uri.UriSchemeHttps && string.IsNullOrEmpty(uri.UserInfo)).ToArray();
            return true;
        }
        catch (JsonException) { return false; }
    }

    public static bool CanRead(ConversationMessage message, string? fingerprint) =>
        TryRead(message.LinksJson, fingerprint, out _);
}
