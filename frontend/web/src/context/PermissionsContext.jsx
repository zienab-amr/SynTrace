import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { useAuth } from './AuthContext.jsx';
import { getMyPermissions } from '../services/permissionsService.js';
import { COMPANY_ADMIN_ONLY, PK } from '../config/permissionKeys.js';

const PermissionsContext = createContext(null);

// Until the backend serves GET /api/permissions/me (older builds answer 404/405/501), keep the previous behaviour:
// administrative keys follow the Admin role name and everything else is left to the API, which answers 403/404.
const LEGACY_ADMIN_KEYS = new Set([
  PK.Clients.Create, PK.Clients.Update, PK.Projects.Create, PK.Projects.Update, PK.Projects.ManageMembers,
  PK.Employees.Create, PK.Employees.Update, PK.Employees.Delete, PK.Employees.AssignRoles,
  PK.Roles.Read, PK.Roles.Create, PK.Roles.Update, PK.Roles.Delete, PK.Roles.ManagePermissions, PK.Audit.Read,
  PK.Jira.ManageProjectMapping, PK.GitHub.ManageBindings,
].map((key) => key.toLowerCase()));

const EMPTY = { status: 'idle', legacy: false, keys: new Set(), isCompanyAdmin: false, roles: [], revision: '', employeeId: '', version: 0 };

export function PermissionsProvider({ children }) {
  const { status: authStatus, user } = useAuth();
  const [state, setState] = useState(EMPTY);
  const lastRevision = useRef(null);
  const inflight = useRef(null);
  const lastStaleRefresh = useRef(0);

  const refresh = useCallback(async () => {
    if (inflight.current) return inflight.current;
    inflight.current = (async () => {
      try {
        const me = await getMyPermissions();
        const changed = lastRevision.current !== null && lastRevision.current !== me.revision;
        lastRevision.current = me.revision;
        setState((current) => ({
          status: 'ready', legacy: false, keys: new Set(me.permissions.map((key) => key.toLowerCase())), isCompanyAdmin: me.isCompanyAdmin,
          roles: me.roles, revision: me.revision, employeeId: me.employeeId, version: current.version + (changed ? 1 : 0),
        }));
        // Cached answers, histories and drafts must not outlive the permissions that produced them.
        if (changed) window.dispatchEvent(new CustomEvent('st:permissions-changed', { detail: { revision: me.revision } }));
      } catch (error) {
        if (error?.status === 401) return;
        if ([404, 405, 501].includes(error?.status)) setState((current) => ({ ...current, status: 'ready', legacy: true }));
        // Any other failure keeps the last known snapshot; the API still enforces every request.
        else setState((current) => (current.status === 'idle' ? { ...current, status: 'error', legacy: true } : current));
      } finally { inflight.current = null; }
    })();
    return inflight.current;
  }, []);

  useEffect(() => {
    if (authStatus === 'authenticated') refresh();
    else { lastRevision.current = null; setState(EMPTY); }
  }, [authStatus, refresh]);

  // apiClient raises this on any 403: the account may have lost a permission since the last snapshot.
  useEffect(() => {
    const onStale = () => {
      const now = Date.now();
      if (now - lastStaleRefresh.current < 3000) return;
      lastStaleRefresh.current = now;
      refresh();
    };
    window.addEventListener('st:permissions-stale', onStale);
    return () => window.removeEventListener('st:permissions-stale', onStale);
  }, [refresh]);

  const value = useMemo(() => {
    const legacyAdmin = (user?.roles || (user?.role ? [user.role] : [])).some((role) => String(role).toLowerCase() === 'admin');
    const can = (key) => {
      const normalized = String(key || '').toLowerCase();
      if (!normalized) return false;
      if (state.status === 'idle') return false;
      if (state.legacy) return LEGACY_ADMIN_KEYS.has(normalized) ? legacyAdmin : true;
      if (state.keys.has(normalized)) return true;
      return COMPANY_ADMIN_ONLY.has(normalized) && state.isCompanyAdmin;
    };
    return {
      ...state,
      loading: state.status === 'idle' || (state.status === 'loading'),
      can,
      canAll: (...keys) => keys.flat().every(can),
      canAny: (...keys) => keys.flat().some(can),
      refresh,
    };
  }, [state, user, refresh]);

  return <PermissionsContext.Provider value={value}>{children}</PermissionsContext.Provider>;
}

export function usePermissions() {
  const context = useContext(PermissionsContext);
  if (!context) throw new Error('usePermissions must be used inside <PermissionsProvider>');
  return context;
}
