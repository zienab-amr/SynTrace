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
  const forceBroadcastAfterReverify = useRef(false);
  const retryTimer = useRef(null);
  const retryCount = useRef(0);

  const clearRetry = useCallback(() => { if (retryTimer.current) { window.clearTimeout(retryTimer.current); retryTimer.current = null; } }, []);

  const refresh = useCallback(() => {
    if (inflight.current) return inflight.current;
    const epoch = sessionScope.epoch();
    setState((current) => (current.status === 'idle' ? { ...current, status: 'loading' } : current));
    let pending;
    pending = (async () => {
      try {
        const me = await getMyPermissions();
        if (!sessionScope.isCurrent(epoch)) return;
        clearRetry();
        retryCount.current = 0;

        const previous = lastSnapshot.current;
        const identityChanged = previous && (previous.employeeId !== me.employeeId || previous.companyId !== me.companyId);
        const revisionChanged = previous && previous.revision !== me.revision;
        const reverified = forceBroadcastAfterReverify.current;
        forceBroadcastAfterReverify.current = false;
        lastSnapshot.current = { revision: me.revision, employeeId: me.employeeId, companyId: me.companyId };

        if (identityChanged) sessionScope.reset('account-switched');
        else if (revisionChanged) sessionScope.invalidate('permissions-changed'); // drops cached protected data

        setState((current) => ({
          status: 'ready',
          keys: new Set(me.permissions.map((key) => key.toLowerCase())),
          // Backend PermissionGrantRules.CanDelegate allows either Roles.DelegateAll or
          // a permission already held by the caller. The current /me DTO exposes Permissions
          // (not a separate Delegatable list), so derive this exact rule from those server grants.
          delegatable: me.delegatable.length
            ? new Set(me.delegatable.map((key) => key.toLowerCase()))
            : new Set(me.permissions.some((key) => key.toLowerCase() === 'roles.delegateall')
              ? ['*'] : me.permissions.map((key) => key.toLowerCase())),
          roles: me.roles, revision: me.revision, employeeId: me.employeeId, companyId: me.companyId,
          isOrganizationManager: me.isOrganizationManager,
          version: current.version + (revisionChanged || identityChanged || reverified ? 1 : 0),
          error: null,
        }));
        if (revisionChanged || identityChanged || reverified) window.dispatchEvent(new CustomEvent('st:permissions-changed', { detail: { revision: me.revision, reverified } }));
      } catch (error) {
        if (!sessionScope.isCurrent(epoch) || isSilentError(error) || error?.status === 401) return; // stale responses and auth failures never grant permissions
        // FAIL CLOSED: an unverifiable permission set grants nothing. Keep retrying with backoff.
        if (lastSnapshot.current) sessionScope.invalidate('permissions-unverifiable');
        setState({ ...EMPTY, status: 'error', error: { status: error?.status ?? null } });
        const delay = RETRY_DELAYS_MS[Math.min(retryCount.current, RETRY_DELAYS_MS.length - 1)];
        retryCount.current += 1;
        clearRetry();
        retryTimer.current = window.setTimeout(() => { retryTimer.current = null; refresh(); }, delay);
      } finally {
        // A superseded request must not clear a newer permission refresh single-flight promise.
        if (inflight.current === pending) inflight.current = null;
      }
    })();
    inflight.current = pending;
    return pending;
  }, [clearRetry]);

  const forceReverify = useCallback(() => {
    // A 403 or an authorization hint means the current snapshot is no longer trusted.
    // Clear private caches and close every permission gate before asking the backend again.
    clearRetry();
    retryCount.current = 0;
    sessionScope.invalidate('permissions-unverified');
    forceBroadcastAfterReverify.current = true;
    inflight.current = null;
    setState((current) => ({ ...EMPTY, status: 'loading', version: current.version + 1 }));
    return refresh();
  }, [refresh, clearRetry]);

  useEffect(() => {
    if (authStatus === 'authenticated') { refresh(); return undefined; }
    clearRetry();
    lastSnapshot.current = null;
    forceBroadcastAfterReverify.current = false;
    retryCount.current = 0;
    setState(EMPTY);
    return undefined;
  }, [authStatus, refresh, clearRetry]);

  useEffect(() => () => clearRetry(), [clearRetry]);

  // Any 403 means the permissions may have moved since the last snapshot.
  useEffect(() => {
    const onStale = () => {
      const now = Date.now();
      if (now - lastStaleRefresh.current < 3000) return;
      lastStaleRefresh.current = now;
      forceReverify();
    };
    // SignalR / notification authorization events (role assigned, permission revoked, ...).
    const onAuthorizationEvent = () => forceReverify();
    window.addEventListener('st:permissions-stale', onStale);
    window.addEventListener('st:authorization-event', onAuthorizationEvent);
    return () => {
      window.removeEventListener('st:permissions-stale', onStale);
      window.removeEventListener('st:authorization-event', onAuthorizationEvent);
    };
  }, [refresh, forceReverify]);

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
      canDelegate: (key) => ready && (state.delegatable.has('*') || state.delegatable.has(String(key || '').toLowerCase())),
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
