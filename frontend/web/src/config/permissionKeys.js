// Permission keys mirror the backend PermissionCatalog (Contracts/Authorization/PermissionCatalog.cs).
// The UI decides what to show from the effective keys in GET /api/permissions/me, never from role names, and there
// is no client-side administrator bypass. The backend remains the authority and answers 401/403/404/409.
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
