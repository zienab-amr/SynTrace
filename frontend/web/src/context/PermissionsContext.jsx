import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { useAuth } from './AuthContext.jsx';
import { getMyPermissions } from '../services/permissionsService.js';
import { sessionScope } from '../lib/sessionScope.js';
import { isSilentError } from '../lib/errors.js';

// Authorization model (contract: GET /api/permissions/me):
//   * The UI decides what to show ONLY from the effective permission keys the backend returns.
//   * Role names ("Admin", "Manager", ...) are display text and are never used for an access decision.
//   * There is no client-side fallback and no administrator bypass. If the permissions cannot be verified the
//     UI FAILS CLOSED: every `can()` is false until a verified snapshot is available.
//   * The backend remains the authority: it still answers 401/403/404/409 for every request.

const PermissionsContext = createContext(null);

const EMPTY = Object.freeze({
  status: 'idle', // idle | loading | ready | error
  keys: new Set(),
  delegatable: new Set(),
  roles: [],
  revision: '',
  employeeId: '',
  companyId: '',
  isOrganizationManager: false, // informational only; never used to grant access
  version: 0,
  error: null,
});

const RETRY_DELAYS_MS = [2000, 5000, 15000, 30000];

export function PermissionsProvider({ children }) {
  const { status: authStatus } = useAuth();
  const [state, setState] = useState(EMPTY);
  const lastSnapshot = useRef(null); // { revision, employeeId, companyId }
  const inflight = useRef(null);
  const lastStaleRefresh = useRef(0);
  const retryTimer = useRef(null);
  const retryCount = useRef(0);

  const clearRetry = () => { if (retryTimer.current) { window.clearTimeout(retryTimer.current); retryTimer.current = null; } };

  const refresh = useCallback(() => {
    if (inflight.current) return inflight.current;
    const epoch = sessionScope.epoch();
    setState((current) => (current.status === 'idle' ? { ...current, status: 'loading' } : current));
    inflight.current = (async () => {
      try {
        const me = await getMyPermissions();
        if (!sessionScope.isCurrent(epoch)) return;
        clearRetry();
        retryCount.current = 0;

        const previous = lastSnapshot.current;
        const identityChanged = previous && (previous.employeeId !== me.employeeId || previous.companyId !== me.companyId);
        const revisionChanged = previous && previous.revision !== me.revision;
        lastSnapshot.current = { revision: me.revision, employeeId: me.employeeId, companyId: me.companyId };

        if (identityChanged) sessionScope.reset('account-switched');
        else if (revisionChanged) sessionScope.invalidate('permissions-changed'); // drops cached protected data

        setState((current) => ({
          status: 'ready',
          keys: new Set(me.permissions.map((key) => key.toLowerCase())),
          delegatable: new Set(me.delegatable.map((key) => key.toLowerCase())),
          roles: me.roles, revision: me.revision, employeeId: me.employeeId, companyId: me.companyId,
          isOrganizationManager: me.isOrganizationManager,
          version: current.version + (revisionChanged || identityChanged ? 1 : 0),
          error: null,
        }));
        if (revisionChanged || identityChanged) window.dispatchEvent(new CustomEvent('st:permissions-changed', { detail: { revision: me.revision } }));
      } catch (error) {
        if (isSilentError(error) || error?.status === 401) return; // 401 is handled by the auth layer
        // FAIL CLOSED: an unverifiable permission set grants nothing. Keep retrying with backoff.
        if (lastSnapshot.current) sessionScope.invalidate('permissions-unverifiable');
        setState({ ...EMPTY, status: 'error', error: { status: error?.status ?? null } });
        const delay = RETRY_DELAYS_MS[Math.min(retryCount.current, RETRY_DELAYS_MS.length - 1)];
        retryCount.current += 1;
        clearRetry();
        retryTimer.current = window.setTimeout(() => { retryTimer.current = null; refresh(); }, delay);
      } finally { inflight.current = null; }
    })();
    return inflight.current;
  }, []);

  useEffect(() => {
    if (authStatus === 'authenticated') { refresh(); return undefined; }
    clearRetry();
    lastSnapshot.current = null;
    retryCount.current = 0;
    setState(EMPTY);
    return undefined;
  }, [authStatus, refresh]);

  useEffect(() => () => clearRetry(), []);

  // Any 403 means the permissions may have moved since the last snapshot.
  useEffect(() => {
    const onStale = () => {
      const now = Date.now();
      if (now - lastStaleRefresh.current < 3000) return;
      lastStaleRefresh.current = now;
      refresh();
    };
    // SignalR / notification authorization events (role assigned, permission revoked, ...).
    const onAuthorizationEvent = () => refresh();
    window.addEventListener('st:permissions-stale', onStale);
    window.addEventListener('st:authorization-event', onAuthorizationEvent);
    return () => {
      window.removeEventListener('st:permissions-stale', onStale);
      window.removeEventListener('st:authorization-event', onAuthorizationEvent);
    };
  }, [refresh]);

  const value = useMemo(() => {
    const ready = state.status === 'ready';
    const can = (key) => ready && Boolean(key) && state.keys.has(String(key).toLowerCase());
    return {
      ...state,
      ready,
      loading: state.status === 'idle' || state.status === 'loading',
      failed: state.status === 'error',
      can,
      canAll: (...keys) => ready && keys.flat().length > 0 && keys.flat().every(can),
      canAny: (...keys) => ready && keys.flat().some(can),
      canDelegate: (key) => ready && state.delegatable.has(String(key || '').toLowerCase()),
      refresh,
    };
  }, [state, refresh]);

  return <PermissionsContext.Provider value={value}>{children}</PermissionsContext.Provider>;
}

export function usePermissions() {
  const context = useContext(PermissionsContext);
  if (!context) throw new Error('usePermissions must be used inside <PermissionsProvider>');
  return context;
}
