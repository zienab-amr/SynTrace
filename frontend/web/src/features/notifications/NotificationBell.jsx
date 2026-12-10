import { useEffect, useRef, useState } from 'react';
import WorkspaceIcon from '../../components/Workspace/common/WorkspaceIcon.jsx';
import { usePermissions } from '../../context/PermissionsContext.jsx';
import { resolveDeepLink, setPendingDeepLink } from '../../lib/deepLink.js';
import { useNotifications } from './NotificationsContext.jsx';
import { LoadingState } from '../../components/common/StateViews.jsx';
import './notifications.css';

export function formatRelative(value) {
  const date = new Date(value);
  if (!value || Number.isNaN(date.getTime())) return '';
  const seconds = Math.round((Date.now() - date.getTime()) / 1000);
  if (seconds < 60) return 'Just now';
  if (seconds < 3600) return `${Math.floor(seconds / 60)} min ago`;
  if (seconds < 86400) return `${Math.floor(seconds / 3600)} h ago`;
  return date.toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
}

/** Opens the notification's destination if (and only if) it is an allow-listed view the account can still open. */
export function useOpenNotification(onDenied) {
  const { can } = usePermissions();
  const { markRead } = useNotifications();
  return (notification) => {
    markRead(notification.id);
    const destination = resolveDeepLink(notification, can);
    if (!destination) return false;
    if (destination.denied) { onDenied?.('You no longer have access to that item.'); return false; }
    setPendingDeepLink({ view: destination.view, params: destination.params });
    window.dispatchEvent(new CustomEvent('st:open-view', { detail: { view: destination.view } }));
    return true;
  };
}

export default function NotificationBell({ onOpenInbox, onToast }) {
  const { items, unread, status, markAllRead, refresh } = useNotifications();
  const open = useOpenNotification(onToast);
  const [expanded, setExpanded] = useState(false);
  const rootRef = useRef(null);

  useEffect(() => {
    if (!expanded) return undefined;
    refresh();
    const onPointer = (event) => { if (!rootRef.current?.contains(event.target)) setExpanded(false); };
    const onKey = (event) => { if (event.key === 'Escape') setExpanded(false); };
    document.addEventListener('pointerdown', onPointer);
    document.addEventListener('keydown', onKey);
    return () => { document.removeEventListener('pointerdown', onPointer); document.removeEventListener('keydown', onKey); };
  }, [expanded, refresh]);

  const preview = items.slice(0, 6);
  return (
    <div className="st-dropdown-anchor st-bell" ref={rootRef}>
      <button type="button" className="st-bell__button" onClick={() => setExpanded((value) => !value)} aria-haspopup="dialog" aria-expanded={expanded}
        aria-label={unread ? `Notifications, ${unread} unread` : 'Notifications'}>
        <WorkspaceIcon name="bell" size={18}/>
        {unread > 0 && <span className="st-bell__badge" aria-hidden="true">{unread > 99 ? '99+' : unread}</span>}
      </button>
      {expanded && (
        <div className="st-popover st-bell__popover" role="dialog" aria-label="Notifications">
          <div className="st-popover__head"><strong>Notifications</strong><button type="button" className="st-bell__link" onClick={markAllRead} disabled={!unread}>Mark all as read</button></div>
          {status === 'loading' && !preview.length ? <LoadingState label="Loading notifications…"/> : null}
          {status === 'error' && !preview.length ? <p className="st-bell__note" role="alert">Notifications could not be loaded. <button type="button" className="st-bell__link" onClick={refresh}>Retry</button></p> : null}
          {status === 'ready' && !preview.length ? <p className="st-bell__note">You’re all caught up.</p> : null}
          <ul className="st-bell__list">
            {preview.map((item) => (
              <li key={item.id}>
                <button type="button" className={`st-bell__item ${item.read ? '' : 'is-unread'}`} onClick={() => { if (open(item)) setExpanded(false); }}>
                  <span className="st-bell__dot" aria-hidden="true"/>
                  <span><strong>{item.title}</strong>{item.body && <small>{item.body}</small>}<em>{formatRelative(item.createdAt)}</em></span>
                </button>
              </li>
            ))}
          </ul>
          <button type="button" className="st-bell__all" onClick={() => { setExpanded(false); onOpenInbox(); }}>Open notification center</button>
        </div>
      )}
    </div>
  );
}
