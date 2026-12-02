using System.Collections.Frozen;
using SynTrace.Application.Contracts.Meetings;

namespace SynTrace.Application.Contracts.Authorization;

// Stable operation identifiers, independent of controller routes and role names.
// Existing meeting keys remain defined in MeetingPermission for compatibility.
public static class PermissionKeys
{
    public static class Employees
    {
        public const string Read = "Employees.Read";
        public const string Create = "Employees.Create";
        public const string Update = "Employees.Update";
        public const string Delete = "Employees.Delete";
        public const string AssignRoles = "Employees.AssignRoles";
    }

    public static class Roles
    {
        public const string Read = "Roles.Read";
        public const string Create = "Roles.Create";
        public const string Update = "Roles.Update";
        public const string Delete = "Roles.Delete";
        public const string ManagePermissions = "Roles.ManagePermissions";
    }

    public static class Clients
    {
        public const string Read = "Clients.Read";
        public const string Create = "Clients.Create";
        public const string Update = "Clients.Update";
        public const string AccessUnlinkedKnowledge = "Clients.AccessUnlinkedKnowledge";
    }

    public static class Projects
    {
        public const string Read = "Projects.Read";
        public const string Create = "Projects.Create";
        public const string Update = "Projects.Update";
        public const string ManageMembers = "Projects.ManageMembers";
    }

    public static class Documentation
    {
        public const string Create = "Documentation.Create";
        public const string ReadPending = "Documentation.ReadPending";
        public const string ReadApproved = "Documentation.ReadApproved";
        public const string Edit = "Documentation.Edit";
        public const string Approve = "Documentation.Approve";
        public const string Delete = "Documentation.Delete";
    }

    public static class Requirements
    {
        public const string Create = "Requirements.Create";
        public const string ReadPending = "Requirements.ReadPending";
        public const string ReadApproved = "Requirements.ReadApproved";
        public const string Edit = "Requirements.Edit";
        public const string Approve = "Requirements.Approve";
        public const string Delete = "Requirements.Delete";
    }

    public static class Jira
    {
        public const string Read = "Jira.Read";
        public const string ManageCompanyConnection = "Jira.ManageCompanyConnection";
        public const string ConnectPersonal = "Jira.ConnectPersonal";
        public const string Sync = "Jira.Sync";
        public const string ManageWebhooks = "Jira.ManageWebhooks";
        public const string ManageProjectMapping = "Jira.ManageProjectMapping";
    }

    public static class GitHub
    {
        public const string ReadActivity = "GitHub.ReadActivity";
        public const string ReadCode = "GitHub.ReadCode";
        public const string ManageCompanyConnection = "GitHub.ManageCompanyConnection";
        public const string ConnectPersonal = "GitHub.ConnectPersonal";
        public const string ManageBindings = "GitHub.ManageBindings";
        public const string Sync = "GitHub.Sync";
    }

    public static class Assistant
    {
        public const string Use = "Assistant.Use";
        public const string ReadHistory = "Assistant.ReadHistory";
        public const string DeleteHistory = "Assistant.DeleteHistory";
    }

    public static class Audit
    {
        public const string Read = "Audit.Read";
    }
}

public sealed record PermissionDefinition(
    string Key, string Module, string Label, string ClaimType, bool RequiresCompanyAdmin = false);

public static class PermissionCatalog
{
    // Keep existing meeting claims readable without rewriting or duplicating them.
    // New non-meeting grants use this claim type; the resolver must match both key and claim type.
    public const string ClaimType = "syntrace:permission";

    // RequiresCompanyAdmin marks security administration that is not delegated by a role grant.
    // Resource scope and existing authorization checks remain independent of this catalog.
    public static IReadOnlyList<PermissionDefinition> All { get; } =
        Array.AsReadOnly<PermissionDefinition>([
        new(PermissionKeys.Employees.Read, "Employees", "Read employees", ClaimType),
        new(PermissionKeys.Employees.Create, "Employees", "Create employees", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.Employees.Update, "Employees", "Update employees", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.Employees.Delete, "Employees", "Delete employees", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.Employees.AssignRoles, "Employees", "Manage employee role assignments", ClaimType, RequiresCompanyAdmin: true),

        new(PermissionKeys.Roles.Read, "Roles", "Read company roles", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.Roles.Create, "Roles", "Create roles", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.Roles.Update, "Roles", "Update roles", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.Roles.Delete, "Roles", "Delete roles", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.Roles.ManagePermissions, "Roles", "Manage role permissions", ClaimType, RequiresCompanyAdmin: true),

        new(PermissionKeys.Clients.Read, "Clients", "Read clients", ClaimType),
        new(PermissionKeys.Clients.Create, "Clients", "Create clients", ClaimType),
        new(PermissionKeys.Clients.Update, "Clients", "Update clients", ClaimType),
        new(PermissionKeys.Clients.AccessUnlinkedKnowledge, "Clients",
            "Access pre-project knowledge for clients across this company (also requires source permissions)", ClaimType),

        new(PermissionKeys.Projects.Read, "Projects", "Read projects and subscribe to project status", ClaimType),
        new(PermissionKeys.Projects.Create, "Projects", "Create projects", ClaimType),
        new(PermissionKeys.Projects.Update, "Projects", "Update projects", ClaimType),
        new(PermissionKeys.Projects.ManageMembers, "Projects", "Manage project members", ClaimType, RequiresCompanyAdmin: true),

        new(PermissionKeys.Documentation.Create, "Documentation", "Create documentation sources", ClaimType),
        new(PermissionKeys.Documentation.ReadPending, "Documentation", "Read unpublished documentation", ClaimType),
        new(PermissionKeys.Documentation.ReadApproved, "Documentation", "Read published documentation", ClaimType),
        new(PermissionKeys.Documentation.Edit, "Documentation", "Edit documentation and retry extraction", ClaimType),
        new(PermissionKeys.Documentation.Approve, "Documentation", "Review and publish documentation", ClaimType),
        new(PermissionKeys.Documentation.Delete, "Documentation", "Withdraw documentation", ClaimType),

        new(PermissionKeys.Requirements.Create, "Requirements", "Create requirement sources", ClaimType),
        new(PermissionKeys.Requirements.ReadPending, "Requirements", "Read unpublished requirement sources", ClaimType),
        new(PermissionKeys.Requirements.ReadApproved, "Requirements", "Read published requirement sources", ClaimType),
        new(PermissionKeys.Requirements.Edit, "Requirements", "Edit requirement sources and retry extraction", ClaimType),
        new(PermissionKeys.Requirements.Approve, "Requirements", "Review and publish requirement sources", ClaimType),
        new(PermissionKeys.Requirements.Delete, "Requirements", "Withdraw requirement sources", ClaimType),

        new(PermissionKeys.Jira.Read, "Jira", "Read authorized Jira information", ClaimType),
        new(PermissionKeys.Jira.ManageCompanyConnection, "Jira", "Manage the company Jira connection", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.Jira.ConnectPersonal, "Jira", "Connect own Jira account", ClaimType),
        new(PermissionKeys.Jira.Sync, "Jira", "Synchronize company Jira data", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.Jira.ManageWebhooks, "Jira", "Manage company Jira webhooks", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.Jira.ManageProjectMapping, "Jira", "Manage project Jira mapping", ClaimType, RequiresCompanyAdmin: true),

        new(PermissionKeys.GitHub.ReadActivity, "GitHub", "Read repository status, commits and pull requests", ClaimType),
        new(PermissionKeys.GitHub.ReadCode, "GitHub", "Read authorized repository code", ClaimType),
        new(PermissionKeys.GitHub.ManageCompanyConnection, "GitHub", "Manage the company GitHub connection", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.GitHub.ConnectPersonal, "GitHub", "Connect own GitHub account", ClaimType),
        new(PermissionKeys.GitHub.ManageBindings, "GitHub", "Manage repository bindings", ClaimType, RequiresCompanyAdmin: true),
        new(PermissionKeys.GitHub.Sync, "GitHub", "Synchronize bound repositories", ClaimType, RequiresCompanyAdmin: true),

        new(PermissionKeys.Assistant.Use, "Assistant", "Ask the assistant", ClaimType),
        new(PermissionKeys.Assistant.ReadHistory, "Assistant", "Read own conversations", ClaimType),
        new(PermissionKeys.Assistant.DeleteHistory, "Assistant", "Delete own conversations", ClaimType),

        new(PermissionKeys.Audit.Read, "Audit", "Read company audit history", ClaimType, RequiresCompanyAdmin: true),

        new(MeetingPermission.ReadApproved, "Meetings", "Read approved meetings", MeetingPermission.ClaimType),
        new(MeetingPermission.UseAgent, "Meetings", "Use the meeting assistant", MeetingPermission.ClaimType),
        new(MeetingPermission.Approve, "Meetings", "Approve meeting items", MeetingPermission.ClaimType),
        new(MeetingPermission.PublishJiraTasks, "Meetings", "Publish meeting drafts to Jira", MeetingPermission.ClaimType),
        new(MeetingPermission.Create, "Meetings", "Create meetings", MeetingPermission.ClaimType),
        new(MeetingPermission.ReadPending, "Meetings", "Read pending meetings", MeetingPermission.ClaimType),
        new(MeetingPermission.Edit, "Meetings", "Edit meeting content and retry extraction", MeetingPermission.ClaimType),
        new(MeetingPermission.Delete, "Meetings", "Delete or withdraw meetings", MeetingPermission.ClaimType),
        new(MeetingPermission.ExportPdf, "Meetings", "Export meeting requirements PDF", MeetingPermission.ClaimType),
        new(MeetingPermission.ManageLiveSessions, "Meetings", "Manage live meeting sessions", MeetingPermission.ClaimType),
        ]);

    private static readonly FrozenDictionary<string, PermissionDefinition> ByKey =
        All.ToFrozenDictionary(definition => definition.Key, StringComparer.Ordinal);

    public static PermissionDefinition? Find(string? key) =>
        key is not null && ByKey.TryGetValue(key, out var definition) ? definition : null;

    public static bool IsKnown(string? key) => Find(key) is not null;
}
