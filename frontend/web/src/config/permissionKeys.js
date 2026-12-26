// Permission identifiers mirror backend PermissionCatalog.cs exactly.
// UI checks effective grants only; backend remains authoritative for every API operation.
export const PK = Object.freeze({
  Employees: { Read: 'Employees.Read', Create: 'Employees.Create', Update: 'Employees.Update', Delete: 'Employees.Delete', AssignRoles: 'Employees.AssignRoles' },
  Roles: { Read: 'Roles.Read', Create: 'Roles.Create', Update: 'Roles.Update', Delete: 'Roles.Delete', ManagePermissions: 'Roles.ManagePermissions', DelegateAll: 'Roles.DelegateAll' },
  Clients: { Read: 'Clients.Read', Create: 'Clients.Create', Update: 'Clients.Update', AccessUnlinkedKnowledge: 'Clients.AccessUnlinkedKnowledge' },
  Projects: { Read: 'Projects.Read', Create: 'Projects.Create', Update: 'Projects.Update', ManageMembers: 'Projects.ManageMembers', AccessAll: 'Projects.AccessAll' },
  Documentation: { Create: 'Documentation.Create', ReadPending: 'Documentation.ReadPending', ReadApproved: 'Documentation.ReadApproved', Edit: 'Documentation.Edit', Approve: 'Documentation.Approve', Delete: 'Documentation.Delete' },
  Requirements: { Create: 'Requirements.Create', ReadPending: 'Requirements.ReadPending', ReadApproved: 'Requirements.ReadApproved', Edit: 'Requirements.Edit', Approve: 'Requirements.Approve', Delete: 'Requirements.Delete' },
  Jira: {
    Read: 'Jira.Read', ManageCompanyConnection: 'Jira.ManageCompanyConnection', ConnectPersonal: 'Jira.ConnectPersonal',
    Sync: 'Jira.Sync', ManageWebhooks: 'Jira.ManageWebhooks', ManageProjectMapping: 'Jira.ManageProjectMapping',
    CreateIssues: 'Jira.CreateIssues', EditIssues: 'Jira.EditIssues', AssignIssues: 'Jira.AssignIssues',
    AddComments: 'Jira.AddComments', TransitionIssues: 'Jira.TransitionIssues', DeleteIssues: 'Jira.DeleteIssues',
    BulkOperations: 'Jira.BulkOperations',
  },
  Tasks: { Read: 'Tasks.Read', ReadOwn: 'Tasks.ReadOwn' },
  GitHub: { ReadActivity: 'GitHub.ReadActivity', ReadCode: 'GitHub.ReadCode', ManageCompanyConnection: 'GitHub.ManageCompanyConnection', ConnectPersonal: 'GitHub.ConnectPersonal', ManageBindings: 'GitHub.ManageBindings', Sync: 'GitHub.Sync' },
  Assistant: { Use: 'Assistant.Use', ReadHistory: 'Assistant.ReadHistory', DeleteHistory: 'Assistant.DeleteHistory' },
  Dashboard: { Read: 'Dashboard.Read' },
  Onboarding: { Manage: 'Onboarding.Manage' },
  KnowledgeGraph: { Read: 'KnowledgeGraph.Read' },
  Notifications: { Read: 'Notifications.Read' },
  Audit: { Read: 'Audit.Read' },
  Meetings: {
    Create: 'Meetings.Create', ReadPending: 'Meetings.ReadPending', ReadApproved: 'Meetings.ReadApproved',
    Edit: 'Meetings.Edit', Approve: 'Meetings.Approve', Delete: 'Meetings.Delete',
    UseAgent: 'Meetings.UseAgent', PublishJiraTasks: 'Meetings.PublishJiraTasks', ExportPdf: 'Meetings.ExportPdf',
    ManageLiveSessions: 'Meetings.ManageLiveSessions',
  },
});

const MODULE_BY_KIND = { meetingnotes: 'Meetings', meeting: 'Meetings', documentation: 'Documentation', requirements: 'Requirements', requirement: 'Requirements' };
export const moduleForKind = (kind) => MODULE_BY_KIND[String(kind || '').replace(/[\s_-]/g, '').toLowerCase()] || null;

export function sourceCapabilities(can, kind) {
  const module = moduleForKind(kind);
  if (!module) return { module: null, canCreate: false, canReadPending: false, canReadApproved: false, canEdit: false, canApprove: false, canDelete: false };
  const has = (action) => can(`${module}.${action}`);
  return {
    module,
    canCreate: has('Create') && has('ReadPending'),
    canReadPending: has('ReadPending'),
    canReadApproved: has('ReadApproved'),
    canEdit: has('Edit'),
    canApprove: has('Approve'),
    canDelete: has('Delete'),
  };
}
