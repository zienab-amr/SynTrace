namespace SynTrace.Application.Contracts.Authorization;

/// <summary>
/// SynTrace-side grants for the chat Jira preview contract. A positive result is
/// necessary, never sufficient: callers must independently authorize the tenant,
/// selected project, exact issue targets, actual Jira actor, and stored confirmation.
/// Meeting draft publication uses its existing separate policy.
/// </summary>
public static class JiraWriteOperationPolicy
{
    // Exact wire names from the AI preview contract. Unknown or differently
    // cased operations are denied; never infer authorization from model output.
    public static string? RequiredPermission(string? operation) => operation switch
    {
        "create" => PermissionKeys.Jira.CreateIssues,
        "edit" => PermissionKeys.Jira.EditIssues,
        "assign" => PermissionKeys.Jira.AssignIssues,
        "comment" => PermissionKeys.Jira.AddComments,
        "transition" => PermissionKeys.Jira.TransitionIssues,
        "delete" => PermissionKeys.Jira.DeleteIssues,
        _ => null
    };

    public static bool CanPropose(EffectivePermissionSnapshot? actor, string? operation)
    {
        if (actor is null || RequiredPermission(operation) is not { } required ||
            !actor.Allows(PermissionKeys.Assistant.Use) ||
            !actor.Allows(PermissionKeys.Projects.Read) ||
            !actor.Allows(PermissionKeys.Jira.Read) ||
            !actor.Allows(required))
            return false;

        // Existing issue mutations require full project task read authority.
        // Tasks.ReadOwn alone cannot authorize arbitrary issue targets.
        return operation == "create" || actor.Allows(PermissionKeys.Tasks.Read);
    }

    // A parent creation with its new subtasks is one top-level action, but
    // every child must be included in the total limit and confirmation.
    // Multiple independent top-level actions require the separate bulk grant.
    public const int MaxActionsIncludingSubtasks = 20;

    public static bool CanProposePlan(EffectivePermissionSnapshot? actor,
        IReadOnlyList<string> topLevelOperations, int totalActionsIncludingSubtasks)
    {
        if (actor is null || topLevelOperations is null || topLevelOperations.Count == 0 ||
            totalActionsIncludingSubtasks < topLevelOperations.Count ||
            totalActionsIncludingSubtasks > MaxActionsIncludingSubtasks)
            return false;
        if (totalActionsIncludingSubtasks > topLevelOperations.Count &&
            !topLevelOperations.Contains("create", StringComparer.Ordinal))
            return false;
        return (topLevelOperations.Count == 1 || actor.Allows(PermissionKeys.Jira.BulkOperations)) &&
            topLevelOperations.All(operation => CanPropose(actor, operation));
    }

    // All mutations require confirmation. This flag identifies the additional
    // explicit bulk/destructive confirmation that cannot be implied by chat text.
    public static bool RequiresExplicitBulkOrDestructiveConfirmation(IReadOnlyList<string> topLevelOperations) =>
        topLevelOperations.Count > 1 || topLevelOperations.Contains("delete", StringComparer.Ordinal);
}
