using System.Security.Cryptography;
using System.Text.Json;
using SynTrace.Domain.Entities;

namespace SynTrace.Application.Contracts.Assistant;

// No trusted per-answer source manifest is available from the current AI contract.
// Persist the entire authorized context fingerprint with citations instead. Equality
// is intentionally conservative: any change hides the entire historical turn.
public static class AssistantHistoryAuthorization
{
    public const string RestrictedText = "Content is unavailable under your current permissions.";

    private sealed record StoredTurn(int Version, string AuthorizationFingerprint,
        IReadOnlyList<AssistantLink> Links);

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
            access.KnowledgePublicationRevision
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
            links = stored.Links;
            return true;
        }
        catch (JsonException) { return false; }
    }

    public static bool CanRead(ConversationMessage message, string? fingerprint) =>
        TryRead(message.LinksJson, fingerprint, out _);
}
