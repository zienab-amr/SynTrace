using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.AspNetCore.DataProtection;
using SynTrace.Application.Exceptions;
using SynTrace.Domain.Entities.Jira;

namespace SynTrace.Infrastructure.Integrations.Jira;

// The token attests to a particular server-rendered review, not to execution
// authority. It is deliberately short lived and cannot be minted by the AI.
public sealed class JiraPreviewReviewToken(IDataProtectionProvider provider)
{
    private readonly ITimeLimitedDataProtector protector = provider
        .CreateProtector("SynTrace.Jira.Preview.Review.v1").ToTimeLimitedDataProtector();

    internal sealed record ResolvedAction(int ActionIndex, string Operation, string? IssueKey,
        JiraMetadataChoice? IssueType, JiraMetadataChoice? SubtaskType, JiraMetadataChoice? Assignee,
        JiraMetadataChoice? Transition, JiraMetadataField[] Fields, JiraMetadataField[] SubtaskFields,
        string? TargetUpdatedAt, string? TargetSummary);

    internal sealed record Review(string Fingerprint, ResolvedAction[] Actions);

    internal static Review Build(JiraWritePreviewRevision row, JiraWriteAuthority scope,
        IReadOnlyList<JiraActionMetadata> metadata)
    {
        static JiraMetadataChoice? Selected(IReadOnlyList<JiraMetadataChoice> choices, string? id) =>
            id is null ? null : choices.SingleOrDefault(c => c.Id == id)
                ?? throw new RequestFailureException(409, "Selected Jira metadata changed.");
        var actions = metadata.OrderBy(a => a.ActionIndex).Select(a => new ResolvedAction(
            a.ActionIndex, a.Operation, a.IssueKey, Selected(a.IssueTypes, a.IssueTypeId),
            Selected(a.SubtaskTypes, a.SubtaskTypeId), Selected(a.Assignees, a.AssigneeAccountId),
            Selected(a.Transitions, a.TransitionId),
            a.Fields.OrderBy(f => f.Key, StringComparer.Ordinal).ToArray(),
            a.SubtaskFields.OrderBy(f => f.Key, StringComparer.Ordinal).ToArray(),
            a.TargetUpdatedAt, a.TargetSummary)).ToArray();

        // Include the exact stored action JSON, tenant/employee/project and
        // provider identity, current authorization revision, and resolved values.
        var hash = Convert.ToHexString(SHA256.HashData(JsonSerializer.SerializeToUtf8Bytes(new
        {
            Version = 2, row.PreviewId, row.Revision, row.CompanyId, row.EmployeeId, row.ProjectId,
            row.ExpiresAtUtc, row.ActionsJson, Scope = scope, Actions = actions
        })));
        return new(hash, actions);
    }

    internal (string Token, DateTime ExpiresAtUtc) Issue(Review review, DateTime previewExpiry)
    {
        var now = DateTime.UtcNow;
        var expiry = now.AddMinutes(5);
        if (previewExpiry < expiry) expiry = previewExpiry;
        if (expiry <= now) throw new RequestFailureException(409, "Jira preview expired.");
        return (protector.Protect(review.Fingerprint, new DateTimeOffset(expiry, TimeSpan.Zero)), expiry);
    }

    internal string Read(string token)
    {
        if (string.IsNullOrWhiteSpace(token) || token.Length > 4096)
            throw new RequestFailureException(400, "A valid Jira review token is required.");
        try { return protector.Unprotect(token); }
        catch (CryptographicException)
        { throw new RequestFailureException(409, "Jira review expired or is invalid. Review the preview again."); }
    }

    internal static bool Matches(string fingerprint, Review review) =>
        string.Equals(fingerprint, review.Fingerprint, StringComparison.Ordinal);
}
