// Deep links from notifications are mapped through an ALLOW-LIST of in-app views. Raw URLs from the API are never
// followed, and the destination view is re-checked against the user's current permissions before opening.
import { safeInternalPath } from './unwrap.js';
import { PK } from '../config/permissionKeys.js';

const VIEW_RULES = {
  assistant: (can) => can(PK.Assistant.Use) && can(PK.Assistant.ReadHistory),
  projects: (can) => can(PK.Projects.Read),
  tasks: (can) => can(PK.Tasks.Read) || can(PK.Tasks.ReadOwn),
  integrations: (can) => can(PK.Jira.Read) || can(PK.Jira.ManageCompanyConnection) || can(PK.Jira.ConnectPersonal) || can(PK.GitHub.ReadActivity) || can(PK.GitHub.ManageCompanyConnection) || can(PK.GitHub.ConnectPersonal),
  roles: (can) => can(PK.Roles.Read),
  team: (can) => can(PK.Employees.Read),
  'meeting-notes': (can) => can(PK.Meetings.ReadApproved) || can(PK.Meetings.ReadPending),
  meetings: (can) => can(PK.Meetings.ReadApproved) || can(PK.Meetings.ReadPending) || can(PK.Meetings.UseAgent),
  traceability: (can) => can(PK.Projects.Read) && can(PK.KnowledgeGraph.Read) && can(PK.Requirements.ReadApproved),
  overview: (can) => can(PK.Dashboard.Read),
};

const KIND_TO_VIEW = {
  assistant: 'assistant', conversation: 'assistant', assistantcompletion: 'assistant',
  role: 'roles', permission: 'roles', permissions: 'roles', authorization: 'overview',
  project: 'projects', task: 'tasks', jira: 'tasks', meeting: 'meetings', meetingnote: 'meeting-notes', publication: 'meetings',
  requirement: 'traceability', traceability: 'traceability', integration: 'integrations',
};

// Shell reads this once when the destination view mounts (see consumePendingDeepLink).
let pending = null;
export const setPendingDeepLink = (value) => { pending = value; };
export function consumePendingDeepLink(view) {
  if (pending && pending.view === view) { const value = pending; pending = null; return value; }
  return null;
}
export const clearPendingDeepLink = () => { pending = null; };

/** -> { view, params } | null. `null` means "no safe in-app destination". */
export function resolveDeepLink(notification, can) {
  const kind = String(notification?.target?.kind || notification?.type || '').replace(/[\s_.-]/g, '').toLowerCase();
  let view = KIND_TO_VIEW[kind];
  if (!view) {
    const path = safeInternalPath(notification?.target?.path);
    const match = /^\/app\/([a-z-]+)/.exec(path);
    if (match && VIEW_RULES[match[1]]) view = match[1];
  }
  if (!view || !VIEW_RULES[view]) return null;
  if (!VIEW_RULES[view](can)) return { view: null, denied: true };
  const { conversationId, projectId, id } = notification.target;
  return { view, params: { conversationId, projectId, id } };
}
