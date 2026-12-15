import { useEffect, useRef, useState } from 'react';
import { useTheme } from '../../../../theme/useTheme.js';
import { getNotificationPreferences, saveNotificationPreferences } from '../../../../features/notifications/notificationsService.js';
import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
import { navigate } from '../../../../router/router.jsx';
import './account-pages.css';

function displayNameFor(user) {
  return user?.name || [user?.firstName, user?.lastName].filter(Boolean).join(' ') || user?.email?.split('@')[0] || 'Workspace member';
}

function initialsForName(value) {
  return String(value || 'ST').split(/[\s._-]+/).filter(Boolean).slice(0, 2).map((part) => part[0]).join('').toUpperCase();
}

function Detail({ label, value, icon = 'info' }) {
  return (
    <div className="st-account-detail">
      <span className="st-account-detail__icon"><WorkspaceIcon name={icon} size={16}/></span>
      <span><small>{label}</small><strong>{value || 'Not provided'}</strong></span>
    </div>
  );
}

export function ProfilePage({ user, roleNames = [], avatar, onPhotoChange, onPhotoRemove, onEditProfile, onOpenSettings }) {
  const fileRef = useRef(null);
  const [photoBusy, setPhotoBusy] = useState(false);
  const [photoError, setPhotoError] = useState('');
  const name = displayNameFor(user);

  const choosePhoto = async (event) => {
    const file = event.target.files?.[0];
    event.target.value = '';
    if (!file) return;
    setPhotoBusy(true);
    setPhotoError('');
    try {
      await onPhotoChange(file);
    } catch (error) {
      setPhotoError(error?.message || 'The profile photo could not be saved.');
    } finally {
      setPhotoBusy(false);
    }
  };

  return (
    <div className="st-page st-account-page">
      <header className="st-account-heading">
        <div><span className="st-eyebrow">ACCOUNT / PROFILE</span><h1>Your profile</h1><p>Manage your personal identity and the information shown across SynTrace.</p></div>
        <button type="button" className="st-account-secondary" onClick={onOpenSettings}><WorkspaceIcon name="settings" size={16}/> Account settings</button>
      </header>

      <section className="st-account-hero">
        <div className="st-account-hero__identity">
          <div className="st-account-avatar st-account-avatar--large" aria-label={`${name} profile photo`}>
            {avatar ? <img src={avatar} alt="Your profile"/> : <span>{initialsForName(name)}</span>}
            <i aria-hidden="true"><WorkspaceIcon name="check" size={13}/></i>
          </div>
          <div className="st-account-hero__copy"><span className="st-account-kicker">SYNTRACE MEMBER</span><h2>{name}</h2><p>{user?.email || 'Email not available'}</p><div className="st-account-tags"><span>{roleNames.join(' · ') || user?.role || 'Workspace member'}</span><span className="st-account-status"><i/> Active account</span></div></div>
        </div>
        <div className="st-account-hero__actions">
          <input ref={fileRef} className="st-account-file" type="file" accept="image/png,image/jpeg,image/webp" onChange={choosePhoto} aria-label="Choose a profile photo"/>
          <button type="button" className="st-account-primary" onClick={() => fileRef.current?.click()} disabled={photoBusy}><WorkspaceIcon name="edit" size={15}/>{photoBusy ? 'Saving photo…' : avatar ? 'Change photo' : 'Add photo'}</button>
          {avatar && <button type="button" className="st-account-quiet" onClick={onPhotoRemove} disabled={photoBusy}>Remove photo</button>}
          <button type="button" className="st-account-secondary" onClick={onEditProfile}><WorkspaceIcon name="edit" size={15}/> Edit details</button>
          {photoError && <p className="st-account-inline-error" role="alert">{photoError}</p>}
        </div>
      </section>

      <div className="st-account-note"><WorkspaceIcon name="info" size={15}/><span>Your profile photo is saved in this browser only. The current profile update API supports your name and phone number, but not photo upload.</span></div>

      <div className="st-account-columns">
        <section className="st-account-card">
          <div className="st-account-card__heading"><div><span className="st-eyebrow">PERSONAL INFORMATION</span><h2>Profile details</h2></div><button type="button" className="st-account-icon-button" onClick={onEditProfile} aria-label="Edit profile details"><WorkspaceIcon name="edit" size={16}/></button></div>
          <div className="st-account-details-grid">
            <Detail label="First name" value={user?.firstName} icon="users"/>
            <Detail label="Last name" value={user?.lastName} icon="users"/>
            <Detail label="Email address" value={user?.email} icon="info"/>
            <Detail label="Phone number" value={user?.phoneNumber} icon="info"/>
          </div>
        </section>
        <section className="st-account-card st-account-card--access">
          <div className="st-account-card__heading"><div><span className="st-eyebrow">WORKSPACE ACCESS</span><h2>Account information</h2></div><span className="st-account-lock"><WorkspaceIcon name="check" size={15}/> Authenticated account</span></div>
          <Detail label="Workspace role" value={roleNames.join(', ') || user?.role || 'Workspace member'} icon="users"/>
          <Detail label="Employee ID" value={user?.id} icon="info"/>
          <Detail label="Company ID" value={user?.companyId} icon="grid"/>
          <p className="st-account-card__footnote">Role permissions and workspace access are managed by your organization.</p>
        </section>
      </div>
    </div>
  );
}

export function SettingsPage({ user, roleNames = [], onOpenProfile, onSignOut }) {
  const { theme, set: setTheme } = useTheme();
  const [motionReduced, setMotionReduced] = useState(false);
  const [notificationItems, setNotificationItems] = useState([]);
  const [notificationStatus, setNotificationStatus] = useState('loading');
  const [notificationError, setNotificationError] = useState('');
  const [notificationSaving, setNotificationSaving] = useState(false);
  const [notificationMessage, setNotificationMessage] = useState('');
  const preferenceKey = `st-account-motion:${encodeURIComponent(String(user?.id || user?.email || 'current'))}`;

  const loadNotifications = async () => {
    setNotificationStatus('loading');
    setNotificationError('');
    try {
      const result = await getNotificationPreferences();
      setNotificationItems(result.items || []);
      setNotificationStatus('ready');
    } catch (error) {
      setNotificationError(error?.data?.detail || error?.data?.message || error?.message || 'Notification preferences could not be loaded.');
      setNotificationStatus('error');
    }
  };

  useEffect(() => {
    try {
      const stored = localStorage.getItem(preferenceKey) === 'true';
      setMotionReduced(stored);
      document.documentElement.dataset.reducedMotion = stored ? 'true' : 'false';
    } catch {
      document.documentElement.dataset.reducedMotion = 'false';
    }
    loadNotifications();
  }, [preferenceKey]);

  const updateMotion = (checked) => {
    setMotionReduced(checked);
    document.documentElement.dataset.reducedMotion = checked ? 'true' : 'false';
    try { localStorage.setItem(preferenceKey, String(checked)); } catch { /* The current page still honors the in-memory choice. */ }
  };

  const toggleNotification = (type, enabled) => {
    setNotificationItems((items) => items.map((item) => item.type === type ? { ...item, inApp: enabled } : item));
    setNotificationError('');
    setNotificationMessage('');
  };

  const saveNotifications = async () => {
    setNotificationSaving(true);
    setNotificationError('');
    setNotificationMessage('');
    try {
      await saveNotificationPreferences({ items: notificationItems });
      setNotificationMessage('Notification preferences saved to your account.');
    } catch (error) {
      setNotificationError(error?.data?.detail || error?.data?.message || error?.message || 'Your notification preferences could not be saved.');
    } finally {
      setNotificationSaving(false);
    }
  };

  return (
    <div className="st-page st-account-page st-settings-page">
      <header className="st-account-heading">
        <div><span className="st-eyebrow">ACCOUNT / PREFERENCES</span><h1>Settings</h1><p>Control your SynTrace experience, notifications and account security.</p></div>
        <button type="button" className="st-account-secondary" onClick={onOpenProfile}><WorkspaceIcon name="users" size={16}/> View profile</button>
      </header>

      <section className="st-account-card st-settings-section">
        <div className="st-account-card__heading"><div><span className="st-eyebrow">APPEARANCE</span><h2>Make SynTrace yours</h2><p>Choose the workspace theme and motion behavior.</p></div><span className="st-settings-section__icon"><WorkspaceIcon name="sliders" size={18}/></span></div>
        <div className="st-settings-row">
          <div><strong>Color theme</strong><small>Your choice is saved on this device and synced across your open tabs.</small></div>
          <div className="st-theme-choice" role="group" aria-label="Color theme">
            <button type="button" className={theme === 'light' ? 'is-selected' : ''} aria-pressed={theme === 'light'} onClick={() => setTheme('light')}><WorkspaceIcon name="spark" size={15}/> Light</button>
            <button type="button" className={theme === 'dark' ? 'is-selected' : ''} aria-pressed={theme === 'dark'} onClick={() => setTheme('dark')}><WorkspaceIcon name="settings" size={15}/> Dark</button>
          </div>
        </div>
        <div className="st-settings-row">
          <div><strong>Reduce motion</strong><small>Limit non-essential interface transitions and animations for this browser.</small></div>
          <label className="st-switch"><input type="checkbox" checked={motionReduced} onChange={(event) => updateMotion(event.target.checked)}/><span/><em>{motionReduced ? 'On' : 'Off'}</em></label>
        </div>
      </section>

      <section className="st-account-card st-settings-section">
        <div className="st-account-card__heading"><div><span className="st-eyebrow">NOTIFICATIONS</span><h2>What should reach you?</h2><p>Manage in-app notification categories for your employee account.</p></div><span className="st-settings-section__icon"><WorkspaceIcon name="bell" size={18}/></span></div>
        {notificationStatus === 'loading' ? <div className="st-settings-state"><span className="st-settings-spinner"/> Loading notification preferences…</div> : null}
        {(notificationStatus === 'error' || (notificationStatus === 'ready' && notificationError)) ? <div className="st-settings-error" role="alert"><span>{notificationError}</span><button type="button" className="st-account-secondary" onClick={loadNotifications}>Try again</button></div> : null}
        {notificationStatus === 'ready' ? <>
          <div className="st-settings-options">{notificationItems.map((item) => <div className="st-settings-row" key={item.type}><div><strong>{item.label}</strong><small>In-app updates and alerts</small></div><label className="st-switch"><input type="checkbox" checked={Boolean(item.inApp)} disabled={item.locked} onChange={(event) => toggleNotification(item.type, event.target.checked)}/><span/><em>{item.inApp ? 'On' : 'Off'}</em></label></div>)}</div>
          <div className="st-settings-actions"><span className="st-settings-feedback" role="status">{notificationMessage}</span><button type="button" className="st-account-primary" onClick={saveNotifications} disabled={notificationSaving}>{notificationSaving ? 'Saving…' : 'Save notification settings'}</button></div>
        </> : null}
      </section>

      <section className="st-account-card st-settings-section">
        <div className="st-account-card__heading"><div><span className="st-eyebrow">SECURITY & ACCESS</span><h2>Protect your account</h2><p>Review your account identity and sign-in controls.</p></div><span className="st-settings-section__icon"><WorkspaceIcon name="check" size={18}/></span></div>
        <div className="st-security-summary"><div className="st-security-summary__mark"><WorkspaceIcon name="users" size={18}/></div><div><strong>{displayNameFor(user)}</strong><small>{user?.email || 'Email unavailable'} · {roleNames.join(', ') || user?.role || 'Workspace member'}</small></div><span className="st-account-lock"><WorkspaceIcon name="check" size={14}/> Signed in</span></div>
        <div className="st-settings-row"><div><strong>Password</strong><small>Use the account recovery flow to verify your identity and set a new password.</small></div><button type="button" className="st-account-secondary" onClick={() => navigate('/forgot-password')}>Reset password <WorkspaceIcon name="arrow" size={14}/></button></div>
        <div className="st-settings-row st-settings-row--last"><div><strong>Current session</strong><small>Sign out of this browser. Multi-device session management is not exposed by the current API.</small></div><button type="button" className="st-account-danger" onClick={onSignOut}><WorkspaceIcon name="logout" size={15}/> Sign out</button></div>
      </section>

      <p className="st-settings-footnote">Theme and motion preferences are stored in this browser. Notification preferences are saved to your SynTrace account.</p>
    </div>
  );
}
