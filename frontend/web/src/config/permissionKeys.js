// Permission keys mirror the backend PermissionCatalog (Contracts/Authorization/PermissionCatalog.cs).
// The UI decides what to show from these keys, never from role names. The backend remains the
// authority and answers 403 (missing permission) or 404 (outside the resource scope).
export const PK = Object.freeze({
  Employees: { Read: 'Employees.Read', Create: 'Employees.Create', Update: 'Employees.Update', Delete: 'Employees.Delete', AssignRoles: 'Employees.AssignRoles' },
  Roles: { Read: 'Roles.Read', Create: 'Roles.Create', Update: 'Roles.Update', Delete: 'Roles.Delete', ManagePermissions: 'Roles.ManagePermissions' },
  Clients: { Read: 'Clients.Read', Create: 'Clients.Create', Update: 'Clients.Update', AccessUnlinkedKnowledge: 'Clients.AccessUnlinkedKnowledge' },
  Projects: { Read: 'Projects.Read', Create: 'Projects.Create', Update: 'Projects.Update', ManageMembers: 'Projects.ManageMembers' },
  Jira: { Read: 'Jira.Read', ConnectPersonal: 'Jira.ConnectPersonal', ManageProjectMapping: 'Jira.ManageProjectMapping', ManageCompanyConnection: 'Jira.ManageCompanyConnection' },
  GitHub: { ReadActivity: 'GitHub.ReadActivity', ConnectPersonal: 'GitHub.ConnectPersonal', ManageBindings: 'GitHub.ManageBindings', ManageCompanyConnection: 'GitHub.ManageCompanyConnection' },
  Assistant: { Use: 'Assistant.Use', ReadHistory: 'Assistant.ReadHistory', DeleteHistory: 'Assistant.DeleteHistory' },
  Audit: { Read: 'Audit.Read' },
  Meetings: {
    Create: 'Meetings.Create', ReadPending: 'Meetings.ReadPending', ReadApproved: 'Meetings.ReadApproved', Edit: 'Meetings.Edit', Approve: 'Meetings.Approve', Delete: 'Meetings.Delete',
    UseAgent: 'Meetings.UseAgent', PublishJiraTasks: 'Meetings.PublishJiraTasks', ExportPdf: 'Meetings.ExportPdf', ManageLiveSessions: 'Meetings.ManageLiveSessions',
  },
});

// Keys the backend marks RequiresCompanyAdmin (not delegable through a role grant). Company admins hold them
// through isCompanyAdmin from GET /api/permissions/me.
export const COMPANY_ADMIN_ONLY = new Set([
  PK.Employees.Create, PK.Employees.Update, PK.Employees.Delete, PK.Employees.AssignRoles,
  PK.Roles.Read, PK.Roles.Create, PK.Roles.Update, PK.Roles.Delete, PK.Roles.ManagePermissions,
  PK.Projects.ManageMembers, PK.Audit.Read,
  PK.Jira.ManageCompanyConnection, PK.Jira.ManageProjectMapping, 'Jira.Sync', 'Jira.ManageWebhooks',
  PK.GitHub.ManageCompanyConnection, PK.GitHub.ManageBindings, 'GitHub.Sync',
].map((key) => key.toLowerCase()));

const MODULE_BY_KIND = { meetingnotes: 'Meetings', meeting: 'Meetings', documentation: 'Documentation', requirements: 'Requirements', requirement: 'Requirements' };
export const moduleForKind = (kind) => MODULE_BY_KIND[String(kind || '').replace(/[\s_-]/g, '').toLowerCase()] || null;

// Per-module knowledge source capabilities. Creating a source needs Create + ReadPending (the new record is pending).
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
