import { useCallback, useEffect, useState } from 'react';
import { useNotifications } from './NotificationsContext.jsx';
import { useOpenNotification, formatRelative } from './NotificationBell.jsx';
import { getNotificationPreferences, saveNotificationPreferences } from './notificationsService.js';
import { EmptyState, ErrorState, LoadingState } from '../../components/common/StateViews.jsx';
import { errorMessage, isSilentError } from '../../lib/errors.js';
import './notifications.css';

function Preferences() {
  const [state, setState] = useState({ status: 'loading', items: [], revision: '', error: '', saving: false, saved: false });
  const load = useCallback(async () => {
    setState((current) => ({ ...current, status: 'loading', error: '', saved: false }));
    try { const data = await getNotificationPreferences(); setState({ status: 'ready', items: data.items, revision: data.revision, error: '', saving: false, saved: false }); }
    catch (error) { if (!isSilentError(error)) setState((current) => ({ ...current, status: 'error', error: errorMessage(error) })); }
  }, []);
  useEffect(() => { load(); }, [load]);

  const toggle = (type) => setState((current) => ({ ...current, saved: false, items: current.items.map((item) => (item.type === type && !item.locked ? { ...item, inApp: !item.inApp } : item)) }));
  const save = async () => {
    setState((current) => ({ ...current, saving: true, error: '', saved: false }));
    try { await saveNotificationPreferences({ items: state.items, revision: state.revision }); await load(); setState((current) => ({ ...current, saved: true })); }
    catch (error) {
      if (isSilentError(error)) return;
      setState((current) => ({ ...current, saving: false, error: errorMessage(error) }));
      if (error?.status === 409) load(); // someone else changed the preferences: reload, never overwrite blindly
    }
  };

  if (state.status === 'loading') return <LoadingState label="Loading preferences…"/>;
  if (state.status === 'error' && !state.items.length) return <ErrorState message={state.error} onRetry={load}/>;
  if (!state.items.length) return <EmptyState title="No configurable notifications" message="Your account has no notification types that can be configured."/>;
  return (
    <section className="st-notif-prefs" aria-label="Notification preferences">
      <p className="st-notif-prefs__intro">Choose which in-app notifications you receive. Security notifications about your access and session cannot be switched off.</p>
      <ul>
        {state.items.map((item) => (
          <li key={item.type}>
            <label><input type="checkbox" checked={item.inApp} disabled={item.locked || state.saving} onChange={() => toggle(item.type)}/><span><strong>{item.label}</strong>{item.locked && <small>Required</small>}</span></label>
          </li>
        ))}
      </ul>
      {state.error && <p className="st-notif-prefs__error" role="alert">{state.error}</p>}
      <div className="st-notif-prefs__actions"><button type="button" className="st-state__button" onClick={save} disabled={state.saving}>{state.saving ? 'Saving…' : 'Save preferences'}</button>{state.saved && <span role="status">Saved</span>}</div>
    </section>
  );
}

export default function NotificationCenterPage({ onToast }) {
  const { items, status, error, unread, nextCursor, loadingMore, refresh, loadMore, markAllRead } = useNotifications();
  const open = useOpenNotification(onToast);
  const [tab, setTab] = useState('inbox');
  const [filter, setFilter] = useState('all');
  const visible = filter === 'unread' ? items.filter((item) => !item.read) : items;

  return (
    <div className="st-notif-page st-view-enter">
      <header className="st-notif-page__head">
        <div><span className="st-eyebrow">IN-APP</span><h1>Notification center</h1><p>Updates about your assistant answers, projects, roles and access.</p></div>
        <div className="st-notif-tabs" role="tablist" aria-label="Notification sections">
          {['inbox', 'preferences'].map((id) => <button key={id} type="button" role="tab" aria-selected={tab === id} className={tab === id ? 'is-active' : ''} onClick={() => setTab(id)}>{id === 'inbox' ? 'Inbox' : 'Preferences'}</button>)}
        </div>
      </header>
      {tab === 'preferences' ? <Preferences/> : (
        <>
          <div className="st-notif-toolbar">
            <div className="st-notif-filter" role="group" aria-label="Filter">
              <button type="button" aria-pressed={filter === 'all'} onClick={() => setFilter('all')}>All</button>
              <button type="button" aria-pressed={filter === 'unread'} onClick={() => setFilter('unread')}>Unread{unread ? ` (${unread})` : ''}</button>
            </div>
            <div><button type="button" className="st-state__button" onClick={refresh}>Refresh</button> <button type="button" className="st-state__button" onClick={markAllRead} disabled={!unread}>Mark all as read</button></div>
          </div>
          {(status === 'idle' || status === 'loading') && !items.length ? <LoadingState label="Loading notifications…"/> : null}
          {status === 'error' && !items.length ? <ErrorState message={error} onRetry={refresh}/> : null}
          {status === 'ready' && !visible.length ? <EmptyState title={filter === 'unread' ? 'No unread notifications' : 'No notifications yet'} message="New activity will appear here in real time."/> : null}
          <ul className="st-notif-list">
            {visible.map((item) => (
              <li key={item.id}>
                <button type="button" className={`st-notif-row ${item.read ? '' : 'is-unread'}`} onClick={() => open(item)}>
                  <span className="st-bell__dot" aria-hidden="true"/>
                  <span className="st-notif-row__body"><strong>{item.title}</strong>{item.body && <small>{item.body}</small>}</span>
                  <em>{formatRelative(item.createdAt)}</em>
                </button>
              </li>
            ))}
          </ul>
          {nextCursor && <div className="st-notif-more"><button type="button" className="st-state__button" onClick={loadMore} disabled={loadingMore}>{loadingMore ? 'Loading…' : 'Load older'}</button></div>}
        </>
      )}
    </div>
  );
}
