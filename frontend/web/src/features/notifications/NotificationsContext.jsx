import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { useAuth } from '../../context/AuthContext.jsx';
import { usePermissions } from '../../context/PermissionsContext.jsx';
import { PK } from '../../config/permissionKeys.js';
import { sessionScope } from '../../lib/sessionScope.js';
import { isSilentError, errorMessage } from '../../lib/errors.js';
import { useHubEvent } from '../../realtime/RealtimeProvider.jsx';
import { HUB_EVENTS } from '../../realtime/hubContract.js';
import { getUnreadCount, listNotifications, markAllNotificationsRead, markNotificationRead } from './notificationsService.js';

const NotificationsContext = createContext(null);
const EMPTY = { status: 'idle', items: [], unread: 0, nextCursor: null, error: '', loadingMore: false };
const POLL_FALLBACK_MS = 60000;

export function NotificationsProvider({ children }) {
  const { status: authStatus } = useAuth();
  const { refresh: refreshPermissions, ready: permissionsReady, can } = usePermissions();
  const canReadNotifications = permissionsReady && can(PK.Notifications.Read);
  const [state, setState] = useState(EMPTY);
  const requestSeq = useRef(0);

  // Everything here is protected data: it is dropped on logout, account switch and permission changes.
  useEffect(() => sessionScope.registerCache(() => { requestSeq.current += 1; setState(EMPTY); }), []);

  const refresh = useCallback(async () => {
    if (authStatus !== 'authenticated' || !canReadNotifications) { requestSeq.current += 1; setState(EMPTY); return; }
    const seq = ++requestSeq.current;
    setState((current) => ({ ...current, status: current.items.length ? current.status : 'loading', error: '' }));
    try {
      const [page, count] = await Promise.all([listNotifications({ limit: 30 }), getUnreadCount()]);
      if (seq !== requestSeq.current) return; // a newer refresh (or a reset) superseded this one
      setState({ status: 'ready', items: page.items, unread: count, nextCursor: page.nextCursor, error: '', loadingMore: false });
    } catch (error) {
      if (isSilentError(error) || seq !== requestSeq.current) return;
      setState((current) => ({ ...current, status: 'error', error: errorMessage(error), items: error?.status === 403 ? [] : current.items }));
    }
  }, [authStatus, canReadNotifications]);


  const loadMore = useCallback(async () => {
    const cursor = state.nextCursor;
    if (!cursor || state.loadingMore) return;
    const seq = requestSeq.current;
    setState((current) => ({ ...current, loadingMore: true }));
    try {
      const page = await listNotifications({ limit: 30, cursor });
      if (seq !== requestSeq.current) return;
      setState((current) => {
        const known = new Set(current.items.map((item) => item.id));
        return { ...current, items: [...current.items, ...page.items.filter((item) => !known.has(item.id))], nextCursor: page.nextCursor, loadingMore: false };
      });
    } catch (error) {
      if (!isSilentError(error)) setState((current) => ({ ...current, loadingMore: false, error: errorMessage(error) }));
    }
  }, [state.nextCursor, state.loadingMore]);

  const markRead = useCallback(async (id) => {
    const target = state.items.find((item) => item.id === id);
    if (!target || target.read) return;
    setState((current) => ({ ...current, unread: Math.max(0, current.unread - 1), items: current.items.map((item) => (item.id === id ? { ...item, read: true } : item)) }));
    try { await markNotificationRead(id); }
    catch (error) {
      if (isSilentError(error)) return;
      // Roll back: the server did not record the read state.
      setState((current) => ({ ...current, unread: current.unread + 1, items: current.items.map((item) => (item.id === id ? { ...item, read: false } : item)), error: errorMessage(error) }));
      if (error?.status === 404) refresh(); // the notification no longer exists / is no longer visible to this account
    }
  }, [state.items, refresh]);

  const markAllRead = useCallback(async () => {
    const snapshot = state;
    setState((current) => ({ ...current, unread: 0, items: current.items.map((item) => ({ ...item, read: true })) }));
    try { await markAllNotificationsRead(); }
    catch (error) { if (!isSilentError(error)) setState({ ...snapshot, error: errorMessage(error) }); }
  }, [state]);

  // Load once the account is authenticated and its permissions are verified.
  useEffect(() => { if (authStatus === 'authenticated' && canReadNotifications) refresh(); else { requestSeq.current += 1; setState(EMPTY); } }, [authStatus, canReadNotifications, refresh]);

  // Real-time: new notification / count change / back online after a dropped connection.
  useHubEvent(HUB_EVENTS.notificationsChanged, async () => { await refreshPermissions(); await refresh(); });
  useEffect(() => {
    const onReconnected = () => refresh();
    const onPermissions = () => refresh(); // the visible set can change with permissions
    window.addEventListener('st:realtime-reconnected', onReconnected);
    window.addEventListener('st:permissions-changed', onPermissions);
    return () => { window.removeEventListener('st:realtime-reconnected', onReconnected); window.removeEventListener('st:permissions-changed', onPermissions); };
  }, [refresh]);

  // Polling fallback only while the hub is not connected.
  useEffect(() => {
    if (authStatus !== 'authenticated' || !canReadNotifications) return undefined;
    const timer = window.setInterval(() => {
      if (document.visibilityState === 'visible' && window.__stRealtimeConnected !== true) refresh();
    }, POLL_FALLBACK_MS);
    return () => window.clearInterval(timer);
  }, [authStatus, canReadNotifications, refresh]);
  useEffect(() => {
    const onStatus = (event) => { window.__stRealtimeConnected = event.detail?.status === 'connected'; };
    window.addEventListener('st:realtime-status', onStatus);
    return () => window.removeEventListener('st:realtime-status', onStatus);
  }, []);

  const value = useMemo(() => ({ ...state, refresh, loadMore, markRead, markAllRead }), [state, refresh, loadMore, markRead, markAllRead]);
  return <NotificationsContext.Provider value={value}>{children}</NotificationsContext.Provider>;
}

export function useNotifications() {
  const context = useContext(NotificationsContext);
  if (!context) throw new Error('useNotifications must be used inside <NotificationsProvider>');
  return context;
}
