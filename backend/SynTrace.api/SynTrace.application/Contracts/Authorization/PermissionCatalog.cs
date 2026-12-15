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
        public const string DelegateAll = "Roles.DelegateAll";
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
        public const string AccessAll = "Projects.AccessAll";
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
        public const string CreateIssues = "Jira.CreateIssues";
        public const string EditIssues = "Jira.EditIssues";
        public const string AssignIssues = "Jira.AssignIssues";
        public const string AddComments = "Jira.AddComments";
        public const string TransitionIssues = "Jira.TransitionIssues";
        public const string DeleteIssues = "Jira.DeleteIssues";
        public const string BulkOperations = "Jira.BulkOperations";
    }

    public static class Tasks
    {
        public const string Read = "Tasks.Read";
        public const string ReadOwn = "Tasks.ReadOwn";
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

    public static class Dashboard
    {
        public const string Read = "Dashboard.Read";
    }

    public static class Onboarding
    {
        public const string Manage = "Onboarding.Manage";
    }

    public static class KnowledgeGraph
    {
        public const string Read = "KnowledgeGraph.Read";
    }

    public static class Notifications
    {
        public const string Read = "Notifications.Read";
    }

    public static class Audit
    {
        public const string Read = "Audit.Read";
    }
}

public sealed record PermissionDefinition(
    string Key, string Module, string Label, string ClaimType, string Description, bool RequiresCompanyAdmin = false);

public static class PermissionCatalog
{
    // Keep existing meeting claims readable without rewriting or duplicating them.
    // New non-meeting grants use this claim type; the resolver must match both key and claim type.
    public const string ClaimType = "syntrace:permission";

    // All organization permissions are delegatable. RequiresCompanyAdmin remains false
    // for legacy clients; feature grants and project scope are independent.
    public static IReadOnlyList<PermissionDefinition> All { get; } =
        Array.AsReadOnly<PermissionDefinition>([
        new(PermissionKeys.Employees.Read, "Employees", "Read employees", ClaimType,
            "List and view employee profiles within your own company, including their assigned roles."),
        new(PermissionKeys.Employees.Create, "Employees", "Create employees", ClaimType,
            "Create employee accounts in your company and assign their initial organization roles."),
        new(PermissionKeys.Employees.Update, "Employees", "Update employees", ClaimType,
            "Update other employee profiles in your company. Editing your own profile is available through the separate self-profile endpoint."),
        new(PermissionKeys.Employees.Delete, "Employees", "Delete employees", ClaimType,
            "Delete employee accounts in your company when their dependent records permit it. The company must retain at least one administrator."),
        new(PermissionKeys.Employees.AssignRoles, "Employees", "Manage employee role assignments", ClaimType,
            "View and change employee role assignments within your company, subject to delegation and last-administrator safeguards."),

        new(PermissionKeys.Roles.Read, "Roles", "Read company roles", ClaimType,
            "List and inspect the roles defined within your company."),
        new(PermissionKeys.Roles.Create, "Roles", "Create roles", ClaimType,
            "Create new company-specific roles. Role creation does not automatically grant permissions."),
        new(PermissionKeys.Roles.Update, "Roles", "Update roles", ClaimType,
            "Update existing company roles, subject to protections for the reserved administrator role."),
        new(PermissionKeys.Roles.Delete, "Roles", "Delete roles", ClaimType,
            "Delete company roles subject to the reserved administrator and assigned-role safeguards."),
        new(PermissionKeys.Roles.ManagePermissions, "Roles", "Manage role permissions", ClaimType,
            "Read the permission catalog and role grants, review suggested defaults, and replace assignable grants using the current revision. Grant changes beyond your own permissions require Roles.DelegateAll."),

        new(PermissionKeys.Roles.DelegateAll, "Roles", "Delegate any organization permission", ClaimType,
            "High-trust delegation authority. Together with the relevant role management or assignment permission, permits granting or assigning permissions you do not personally hold. Grant only to trusted organization security managers."),

        new(PermissionKeys.Clients.Read, "Clients", "Read clients", ClaimType,
            "List and view client records within the company according to existing client and resource access rules."),
        new(PermissionKeys.Clients.Create, "Clients", "Create clients", ClaimType,
            "Create a client record within your company."),
        new(PermissionKeys.Clients.Update, "Clients", "Update clients", ClaimType,
            "Update an existing client record in your company, subject to client access rules."),
        new(PermissionKeys.Clients.AccessUnlinkedKnowledge, "Clients",
            "Access pre-project knowledge for clients across this company (also requires source permissions)", ClaimType,
            "Access client knowledge that has not yet been linked to a project. The matching knowledge-kind and operation permissions are still required."),

        new(PermissionKeys.Projects.Read, "Projects", "Read projects and subscribe to project status", ClaimType,
            "List and view authorized projects and their members. Real-time GitHub project status also requires GitHub.ReadActivity."),
        new(PermissionKeys.Projects.Create, "Projects", "Create projects", ClaimType,
            "Create a project for a client in your company. A delegated creator receives membership in the new project."),
        new(PermissionKeys.Projects.Update, "Projects", "Update projects", ClaimType,
            "Change the name, description and status of a project you are authorized to access."),
        new(PermissionKeys.Projects.ManageMembers, "Projects", "Manage project members", ClaimType,
            "Add, remove or change project memberships for employees in your company."),

        new(PermissionKeys.Projects.AccessAll, "Projects", "Access all organization projects", ClaimType,
            "Extends project scope to every project in your company, including synced Jira projects not yet mapped to SynTrace. Separate operation and source permissions are still required."),

        new(PermissionKeys.Documentation.Create, "Documentation", "Create documentation sources", ClaimType,
            "Submit documentation as text or supported files for an authorized client or project and initiate its processing."),
        new(PermissionKeys.Documentation.ReadPending, "Documentation", "Read unpublished documentation", ClaimType,
            "View unpublished documentation and its processing or review results within your authorized scope."),
        new(PermissionKeys.Documentation.ReadApproved, "Documentation", "Read published documentation", ClaimType,
            "View approved documentation within your authorized scope. Assistant access also requires the assistant and project permissions."),
        new(PermissionKeys.Documentation.Edit, "Documentation", "Edit documentation and retry extraction", ClaimType,
            "Submit new documentation versions, edit or retry processing where permitted. Other operation and source-state checks still apply."),
        new(PermissionKeys.Documentation.Approve, "Documentation", "Review and publish documentation", ClaimType,
            "Review and approve documentation for publication within your authorized scope, subject to required read access and source-state checks."),
        new(PermissionKeys.Documentation.Delete, "Documentation", "Withdraw documentation", ClaimType,
            "Withdraw documentation within your authorized scope, subject to its state and any additional required grants."),

        new(PermissionKeys.Requirements.Create, "Requirements", "Create requirement sources", ClaimType,
            "Submit requirement sources as text or supported files for an authorized client or project and initiate processing."),
        new(PermissionKeys.Requirements.ReadPending, "Requirements", "Read unpublished requirement sources", ClaimType,
            "View unpublished requirement sources and their processing or review results within your authorized scope."),
        new(PermissionKeys.Requirements.ReadApproved, "Requirements", "Read published requirement sources", ClaimType,
            "View approved requirement sources within your authorized scope. Assistant access also requires the assistant and project permissions."),
        new(PermissionKeys.Requirements.Edit, "Requirements", "Edit requirement sources and retry extraction", ClaimType,
            "Submit new requirement versions, edit or retry processing where permitted. Other operation and source-state checks still apply."),
        new(PermissionKeys.Requirements.Approve, "Requirements", "Review and publish requirement sources", ClaimType,
            "Review and approve requirement sources for publication within your authorized scope, subject to required read access and source-state checks."),
        new(PermissionKeys.Requirements.Delete, "Requirements", "Withdraw requirement sources", ClaimType,
            "Withdraw requirement sources within your authorized scope, subject to their state and any additional required grants."),

        new(PermissionKeys.Jira.Read, "Jira", "Read authorized Jira information", ClaimType,
            "Read Jira information available through authorized project mappings, including assistant Jira context and permitted ticket references in GitHub activity. Does not grant Jira write access."),
        new(PermissionKeys.Jira.ManageCompanyConnection, "Jira", "Manage the company Jira connection", ClaimType,
            "Connect, select or disconnect the company Jira integration using authorized OAuth flows."),
        new(PermissionKeys.Jira.ConnectPersonal, "Jira", "Connect own Jira account", ClaimType,
            "Connect your own Jira identity to your employee account on the company's connected Jira site."),
        new(PermissionKeys.Jira.Sync, "Jira", "Synchronize company Jira data", ClaimType,
            "Start company Jira synchronization, view synchronization status and request webhook re-registration."),
        new(PermissionKeys.Jira.ManageWebhooks, "Jira", "Manage company Jira webhooks", ClaimType,
            "Configure and inspect the company Jira administrator webhook integration."),
        new(PermissionKeys.Jira.ManageProjectMapping, "Jira", "Manage project Jira mapping", ClaimType,
            "List available Jira projects and map or unmap them to projects within your company."),

        new(PermissionKeys.Jira.CreateIssues, "Jira", "Create Jira issues", ClaimType,
            "Propose and confirm creation of Jira issues and subtasks in an authorized mapped project. Actual Jira actor permissions, required fields and explicit confirmation are independently checked."),
        new(PermissionKeys.Jira.EditIssues, "Jira", "Edit Jira issues", ClaimType,
            "Propose and confirm supported field changes on authorized Jira issues. Does not grant assignment, transition, comments or deletion."),
        new(PermissionKeys.Jira.AssignIssues, "Jira", "Assign Jira issues", ClaimType,
            "Propose and confirm assignment of authorized Jira issues to accounts that Jira reports as assignable. Ambiguous names require user selection."),
        new(PermissionKeys.Jira.AddComments, "Jira", "Add Jira comments", ClaimType,
            "Propose and confirm adding comments to authorized Jira issues. Does not grant issue editing or deletion."),
        new(PermissionKeys.Jira.TransitionIssues, "Jira", "Transition Jira issues", ClaimType,
            "Propose and confirm a transition available to the actual Jira actor on an authorized issue. Does not bypass workflow restrictions."),
        new(PermissionKeys.Jira.DeleteIssues, "Jira", "Delete Jira issues", ClaimType,
            "Propose deletion of authorized Jira issues. Execution requires explicit destructive confirmation of the exact targets and actual Jira delete authority."),
        new(PermissionKeys.Jira.BulkOperations, "Jira", "Perform bulk Jira changes", ClaimType,
            "Allows a preview containing multiple top-level Jira actions. Each action still requires its own operation permission and target authorization; execution requires explicit bulk confirmation."),

        new(PermissionKeys.Tasks.Read, "Tasks", "Read project tasks and bugs", ClaimType,
            "List and inspect synchronized Jira issues, including bugs, within authorized project scope. Also requires Projects.Read and Jira.Read."),
        new(PermissionKeys.Tasks.ReadOwn, "Tasks", "Read my assigned tasks and bugs", ClaimType,
            "List and inspect your own assigned Jira issues within authorized project scope using your verified linked Jira identity. Also requires Projects.Read and Jira.Read."),

        new(PermissionKeys.GitHub.ReadActivity, "GitHub", "Read repository status, commits and pull requests", ClaimType,
            "Read repository status, synchronized commits and pull requests for authorized active repository bindings. Does not grant code-reading access."),
        new(PermissionKeys.GitHub.ReadCode, "GitHub", "Read authorized repository code", ClaimType,
            "Allow the assistant to use authorized indexed repository code within active project bindings. Does not grant GitHub activity access or repository administration."),
        new(PermissionKeys.GitHub.ManageCompanyConnection, "GitHub", "Manage the company GitHub connection", ClaimType,
            "Connect, authorize, inspect or disconnect the company's GitHub App installation."),
        new(PermissionKeys.GitHub.ConnectPersonal, "GitHub", "Connect own GitHub account", ClaimType,
            "Connect your own GitHub identity to your employee account using the personal OAuth flow."),
        new(PermissionKeys.GitHub.ManageBindings, "GitHub", "Manage repository bindings", ClaimType,
            "List available repositories and map or unmap repository bindings for projects within your company."),
        new(PermissionKeys.GitHub.Sync, "GitHub", "Synchronize bound repositories", ClaimType,
            "Request synchronization of an authorized bound repository within your company."),

        new(PermissionKeys.Assistant.Use, "Assistant", "Ask the assistant", ClaimType,
            "Submit questions to the assistant. Projects.Read and the relevant source permissions and resource scopes are also required."),
        new(PermissionKeys.Assistant.ReadHistory, "Assistant", "Read own conversations", ClaimType,
            "List your own conversations and read their messages and sources when current authorization still permits access."),
        new(PermissionKeys.Assistant.DeleteHistory, "Assistant", "Delete own conversations", ClaimType,
            "Delete your own saved conversations. Does not grant access to other employees' conversation history."),

        new(PermissionKeys.Dashboard.Read, "Dashboard", "Read dashboard statistics", ClaimType,
            "View aggregated workspace statistics. Each metric also requires its underlying feature permission and authorized resource scope."),

        new(PermissionKeys.Onboarding.Manage, "Onboarding", "Manage organization onboarding", ClaimType,
            "Read and save company setup progress, view basic setup readiness, and complete or dismiss the company wizard. Does not grant employee creation, project creation, integration management or personal preference access."),

        new(PermissionKeys.KnowledgeGraph.Read, "Knowledge Graph", "Explore authorized knowledge graph", ClaimType,
            "Explore graph nodes and relationships within allowed projects and independently authorized Jira, GitHub and approved knowledge sources. Requires Projects.Read."),

        new(PermissionKeys.Notifications.Read, "Notifications", "Read and manage own notifications", ClaimType,
            "View and manage your own in-app notifications and delivery preferences. Source and project permissions are independently enforced."),

        new(PermissionKeys.Audit.Read, "Audit", "Read company audit history", ClaimType,
            "Inspect the security and authorization audit history available for your own company."),

        new(MeetingPermission.ReadApproved, "Meetings", "Read approved meetings", MeetingPermission.ClaimType,
            "Read approved meetings and their requirements or open questions within your authorized scope."),
        new(MeetingPermission.UseAgent, "Meetings", "Use the meeting assistant", MeetingPermission.ClaimType,
            "Use meeting AI assistance or rewrite pending meeting documents when the other required meeting grants and resource checks are satisfied."),
        new(MeetingPermission.Approve, "Meetings", "Approve meeting items", MeetingPermission.ClaimType,
            "Review and approve pending meeting items. Review also requires Meetings.ReadPending."),
        new(MeetingPermission.PublishJiraTasks, "Meetings", "Publish meeting drafts to Jira", MeetingPermission.ClaimType,
            "Publish approved meeting task drafts to Jira. Requires Meetings.ReadApproved and an authorized project and Jira connection."),
        new(MeetingPermission.Create, "Meetings", "Create meetings", MeetingPermission.ClaimType,
            "Create meeting records or submit meeting sources for processing. Also requires Meetings.ReadPending."),
        new(MeetingPermission.ReadPending, "Meetings", "Read pending meetings", MeetingPermission.ClaimType,
            "View pending or unpublished meetings and their processing results within your authorized scope."),
        new(MeetingPermission.Edit, "Meetings", "Edit meeting content and retry extraction", MeetingPermission.ClaimType,
            "Edit pending meeting content or retry extraction with Meetings.ReadPending; edit approved extracted requirements with Meetings.ReadApproved where permitted."),
        new(MeetingPermission.Delete, "Meetings", "Delete or withdraw meetings", MeetingPermission.ClaimType,
            "Delete or withdraw meetings within your authorized scope. Approved meeting deletion may also require approval authority."),
        new(MeetingPermission.ExportPdf, "Meetings", "Export meeting requirements PDF", MeetingPermission.ClaimType,
            "Download the requirements PDF for an approved meeting. Also requires Meetings.ReadApproved."),
        new(MeetingPermission.ManageLiveSessions, "Meetings", "Manage live meeting sessions", MeetingPermission.ClaimType,
            "Manage live meeting sessions in authorized projects. Live assistance also requires Meetings.UseAgent and Meetings.ReadApproved."),
        ]);

    private static readonly FrozenDictionary<string, PermissionDefinition> ByKey =
        All.ToFrozenDictionary(definition => definition.Key, StringComparer.Ordinal);

    public static PermissionDefinition? Find(string? key) =>
        key is not null && ByKey.TryGetValue(key, out var definition) ? definition : null;

    public static bool IsKnown(string? key) => Find(key) is not null;
}
