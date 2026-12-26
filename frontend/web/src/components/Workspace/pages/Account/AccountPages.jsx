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

function Detail({ label, value, icon = 'info', hint }) {
  return (
    <div className="st-account-detail">
      <span className="st-account-detail__icon"><WorkspaceIcon name={icon} size={17}/></span>
      <span className="st-account-detail__copy"><small>{label}</small><strong title={value || undefined}>{value || 'Not provided'}</strong>{hint && <em>{hint}</em>}</span>
    </div>
  );
}

function SectionHeading({ eyebrow, title, description, icon }) {
  return (
    <div className="st-account-card__heading">
      <div><span className="st-eyebrow">{eyebrow}</span><h2>{title}</h2>{description && <p>{description}</p>}</div>
      {icon && <span className="st-settings-section__icon"><WorkspaceIcon name={icon} size={19}/></span>}
    </div>
  );
}

export function ProfilePage({ user, roleNames = [], avatar, onPhotoChange, onPhotoRemove, onEditProfile, onOpenSettings }) {
  const fileRef = useRef(null);
  const [photoBusy, setPhotoBusy] = useState(false);
  const [photoError, setPhotoError] = useState('');
  const name = displayNameFor(user);
  const roles = roleNames.filter(Boolean);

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
    <div className="st-page st-account-page st-profile-page">
      <header className="st-account-heading">
        <div>
          <div className="st-account-breadcrumb"><span>Workspace</span><WorkspaceIcon name="arrow" size={12}/><strong>My profile</strong></div>
          <span className="st-eyebrow">ACCOUNT CENTER</span>
          <h1>My profile</h1>
          <p>Manage your identity and review the account details connected to your SynTrace workspace.</p>
        </div>
        <button type="button" className="st-account-secondary" onClick={onOpenSettings}><WorkspaceIcon name="settings" size={16}/> Account settings <WorkspaceIcon name="arrow" size={13}/></button>
      </header>

      <section className="st-account-hero st-profile-hero">
        <div className="st-profile-hero__cover" aria-hidden="true"><span/><span/><span/></div>
        <div className="st-account-hero__content">
          <div className="st-account-hero__identity">
            <div className="st-account-avatar st-account-avatar--large" aria-label={`${name} profile photo`}>
              {avatar ? <img src={avatar} alt="Your profile"/> : <span>{initialsForName(name)}</span>}
              <i aria-hidden="true"><WorkspaceIcon name="check" size={13}/></i>
            </div>
            <div className="st-account-hero__copy">
              <span className="st-account-kicker">SYNTRACE ACCOUNT</span>
              <h2>{name}</h2>
              <p>{user?.email || 'Email not available'}</p>
              <div className="st-account-tags">
                <span className="st-account-status"><i/> Active account</span>
                <span>{roles.length ? roles.join(' · ') : user?.role || 'Workspace member'}</span>
              </div>
            </div>
          </div>
          <div className="st-account-hero__actions">
            <input ref={fileRef} className="st-account-file" type="file" accept="image/png,image/jpeg,image/webp" onChange={choosePhoto} aria-label="Choose a profile photo"/>
            <button type="button" className="st-account-primary" onClick={() => fileRef.current?.click()} disabled={photoBusy}><WorkspaceIcon name="edit" size={15}/>{photoBusy ? 'Saving photo…' : avatar ? 'Change photo' : 'Add profile photo'}</button>
            {avatar && <button type="button" className="st-account-quiet" onClick={onPhotoRemove} disabled={photoBusy}>Remove</button>}
            <button type="button" className="st-account-secondary" onClick={onEditProfile}><WorkspaceIcon name="edit" size={15}/> Edit profile</button>
            {photoError && <p className="st-account-inline-error" role="alert">{photoError}</p>}
          </div>
        </div>
      </section>

      <div className="st-account-note"><WorkspaceIcon name="info" size={16}/><span><strong>Profile photo storage:</strong> your photo is saved in this browser only. The current SynTrace profile API supports your name and phone number, but does not expose photo upload.</span></div>

      <div className="st-profile-layout">
        <div className="st-profile-main-column">
          <section className="st-account-card st-profile-card">
            <SectionHeading eyebrow="PERSONAL INFORMATION" title="Personal details" description="The personal information currently associated with your account." icon="users"/>
            <div className="st-account-details-grid">
              <Detail label="First name" value={user?.firstName} icon="users"/>
              <Detail label="Last name" value={user?.lastName} icon="users"/>
              <Detail label="Email address" value={user?.email} icon="info" hint="Email is managed by your account identity."/>
              <Detail label="Phone number" value={user?.phoneNumber} icon="info"/>
            </div>
            <div className="st-account-card__footer"><span>Need to update your details?</span><button type="button" className="st-account-text-button" onClick={onEditProfile}>Edit personal information <WorkspaceIcon name="arrow" size={14}/></button></div>
          </section>

          <section className="st-account-card st-profile-card">
            <SectionHeading eyebrow="ORGANIZATION" title="Workspace membership" description="Your identity within the company workspace." icon="grid"/>
            <div className="st-account-details-grid">
              <Detail label="Company ID" value={user?.companyId} icon="grid"/>
              <Detail label="Employee ID" value={user?.id} icon="info"/>
              <Detail label="Workspace role" value={roles.join(', ') || user?.role} icon="users"/>
              <Detail label="Account status" value="Active" icon="check" hint="You are currently signed in."/>
            </div>
            <p className="st-account-card__footnote">Workspace roles and permissions are assigned by your organization. Contact an administrator if your access needs to change.</p>
          </section>
        </div>

        <aside className="st-profile-side-column">
          <section className="st-account-card st-profile-side-card">
            <div className="st-profile-side-card__mark"><WorkspaceIcon name="check" size={20}/></div>
            <span className="st-eyebrow">ACCOUNT STATUS</span>
            <h2>Your account is active</h2>
            <p>Your current session is authenticated and your workspace access is determined by your assigned permissions.</p>
            <div className="st-profile-status-line"><i/> Signed in as {name}</div>
          </section>
          <section className="st-account-card st-profile-side-card">
            <SectionHeading eyebrow="QUICK ACCESS" title="Account controls" icon="settings"/>
            <button type="button" className="st-account-action-link" onClick={onEditProfile}><span className="st-account-action-link__icon"><WorkspaceIcon name="edit" size={16}/></span><span><strong>Edit profile</strong><small>Update your name and phone number</small></span><WorkspaceIcon name="arrow" size={14}/></button>
            <button type="button" className="st-account-action-link" onClick={onOpenSettings}><span className="st-account-action-link__icon"><WorkspaceIcon name="sliders" size={16}/></span><span><strong>Preferences</strong><small>Appearance and notifications</small></span><WorkspaceIcon name="arrow" size={14}/></button>
            <button type="button" className="st-account-action-link" onClick={() => navigate('/forgot-password')}><span className="st-account-action-link__icon"><WorkspaceIcon name="check" size={16}/></span><span><strong>Password & security</strong><small>Open the secure password reset flow</small></span><WorkspaceIcon name="arrow" size={14}/></button>
          </section>
        </aside>
      </div>
    </div>
  );
}

const SETTINGS_SECTIONS = [
  { id: 'general', label: 'General', description: 'Account overview', icon: 'grid' },
  { id: 'appearance', label: 'Appearance', description: 'Theme and motion', icon: 'spark' },
  { id: 'notifications', label: 'Notifications', description: 'What reaches you', icon: 'bell' },
  { id: 'security', label: 'Security', description: 'Password and sessions', icon: 'check' },
  { id: 'privacy', label: 'Privacy', description: 'Your account data', icon: 'info' },
];

export function SettingsPage({ user, roleNames = [], avatar, onOpenProfile, onSignOut }) {
  const { theme, set: setTheme } = useTheme();
  const [activeSection, setActiveSection] = useState('general');
  const [motionReduced, setMotionReduced] = useState(false);
  const [notificationItems, setNotificationItems] = useState([]);
  const [notificationStatus, setNotificationStatus] = useState('idle');
  const [notificationError, setNotificationError] = useState('');
  const [notificationSaving, setNotificationSaving] = useState(false);
  const [notificationMessage, setNotificationMessage] = useState('');
  const preferenceKey = `st-account-motion:${encodeURIComponent(String(user?.id || user?.email || 'current'))}`;
  const name = displayNameFor(user);
  const roles = roleNames.filter(Boolean);

  const loadNotifications = async () => {
    setNotificationStatus('loading');
    setNotificationError('');
    try {
      const result = await getNotificationPreferences();
      setNotificationItems(Array.isArray(result.items) ? result.items : []);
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
  }, [preferenceKey]);

  useEffect(() => {
    if (activeSection === 'notifications' && notificationStatus === 'idle') loadNotifications();
  }, [activeSection, notificationStatus]);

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
      setNotificationMessage('Your notification preferences have been saved.');
    } catch (error) {
      setNotificationError(error?.data?.detail || error?.data?.message || error?.message || 'Your notification preferences could not be saved.');
    } finally {
      setNotificationSaving(false);
    }
  };

  const activeMeta = SETTINGS_SECTIONS.find((section) => section.id === activeSection) || SETTINGS_SECTIONS[0];

  return (
    <div className="st-page st-account-page st-settings-page">
      <header className="st-account-heading">
        <div>
          <div className="st-account-breadcrumb"><span>Workspace</span><WorkspaceIcon name="arrow" size={12}/><strong>Settings</strong></div>
          <span className="st-eyebrow">ACCOUNT CENTER</span>
          <h1>Settings</h1>
          <p>Personalize your SynTrace experience and manage your account preferences.</p>
        </div>
        <button type="button" className="st-account-secondary" onClick={onOpenProfile}><WorkspaceIcon name="users" size={16}/> My profile <WorkspaceIcon name="arrow" size={13}/></button>
      </header>

      <div className="st-settings-shell">
        <nav className="st-settings-nav" aria-label="Settings sections">
          <div className="st-settings-nav__intro"><span className="st-eyebrow">PREFERENCES</span><strong>Manage settings</strong><small>Choose a section to configure.</small></div>
          <div className="st-settings-nav__items">
            {SETTINGS_SECTIONS.map((section) => (
              <button type="button" key={section.id} className={`st-settings-nav__item ${activeSection === section.id ? 'is-active' : ''}`} aria-current={activeSection === section.id ? 'page' : undefined} onClick={() => setActiveSection(section.id)}>
                <span className="st-settings-nav__icon"><WorkspaceIcon name={section.icon} size={17}/></span>
                <span className="st-settings-nav__copy"><strong>{section.label}</strong><small>{section.description}</small></span>
                <WorkspaceIcon name="arrow" size={14}/>
              </button>
            ))}
          </div>
          <div className="st-settings-nav__footer"><span className="st-settings-nav__avatar">{avatar ? <img src={avatar} alt=""/> : initialsForName(name)}</span><span><strong>{name}</strong><small>{user?.email || 'Signed-in account'}</small></span></div>
        </nav>

        <div className="st-settings-content" key={activeSection}>
          <div className="st-settings-content__heading"><div><span className="st-eyebrow">SETTINGS / {activeMeta.label.toUpperCase()}</span><h2>{activeMeta.label}</h2><p>{activeMeta.description} for your SynTrace account.</p></div><span className="st-settings-content__heading-icon"><WorkspaceIcon name={activeMeta.icon} size={21}/></span></div>

          {activeSection === 'general' && <>
            <section className="st-account-card st-settings-panel">
              <SectionHeading eyebrow="YOUR ACCOUNT" title="Account overview" description="A snapshot of the identity currently signed in to SynTrace." icon="users"/>
              <div className="st-settings-account-summary"><span className="st-settings-account-avatar">{avatar ? <img src={avatar} alt=""/> : initialsForName(name)}</span><div><strong>{name}</strong><small>{user?.email || 'Email not available'}</small><span className="st-account-status"><i/> Active session</span></div><button type="button" className="st-account-secondary" onClick={onOpenProfile}>View profile <WorkspaceIcon name="arrow" size={13}/></button></div>
              <div className="st-account-details-grid st-settings-general-grid">
                <Detail label="First name" value={user?.firstName} icon="users"/>
                <Detail label="Last name" value={user?.lastName} icon="users"/>
                <Detail label="Phone number" value={user?.phoneNumber} icon="info"/>
                <Detail label="Workspace roles" value={roles.join(', ') || user?.role} icon="grid"/>
              </div>
            </section>
            <section className="st-account-card st-settings-panel">
              <SectionHeading eyebrow="WORKSPACE" title="Organization access" description="Your workspace access is controlled by the permissions assigned to your account." icon="check"/>
              <div className="st-account-details-grid">
                <Detail label="Company ID" value={user?.companyId} icon="grid"/>
                <Detail label="Employee ID" value={user?.id} icon="info"/>
              </div>
              <p className="st-account-card__footnote">Contact your workspace administrator if you need a role or permission changed.</p>
            </section>
          </>}

          {activeSection === 'appearance' && <>
            <section className="st-account-card st-settings-panel">
              <SectionHeading eyebrow="COLOR THEME" title="Choose your appearance" description="Select the workspace theme that feels right for your setup." icon="spark"/>
              <div className="st-theme-previews" role="group" aria-label="Color theme">
                <button type="button" className={`st-theme-preview ${theme === 'light' ? 'is-selected' : ''}`} aria-pressed={theme === 'light'} onClick={() => setTheme('light')}>
                  <span className="st-theme-preview__screen st-theme-preview__screen--light"><i/><i/><i/><b/></span><span className="st-theme-preview__label"><strong>Light</strong><small>Bright, clear surfaces</small></span><span className="st-theme-preview__check"><WorkspaceIcon name="check" size={13}/></span>
                </button>
                <button type="button" className={`st-theme-preview ${theme === 'dark' ? 'is-selected' : ''}`} aria-pressed={theme === 'dark'} onClick={() => setTheme('dark')}>
                  <span className="st-theme-preview__screen st-theme-preview__screen--dark"><i/><i/><i/><b/></span><span className="st-theme-preview__label"><strong>Dark</strong><small>Low-light workspace</small></span><span className="st-theme-preview__check"><WorkspaceIcon name="check" size={13}/></span>
                </button>
              </div>
              <p className="st-account-card__footnote">Your theme preference is stored on this device and applied across the workspace.</p>
            </section>
            <section className="st-account-card st-settings-panel">
              <SectionHeading eyebrow="ACCESSIBILITY" title="Motion preferences" description="Reduce interface motion while keeping essential feedback visible." icon="sliders"/>
              <div className="st-settings-feature-row"><span className="st-settings-feature-row__icon"><WorkspaceIcon name="spark" size={18}/></span><div><strong>Reduce motion</strong><small>Limit non-essential transitions and animations in this browser.</small></div><label className="st-switch"><input type="checkbox" checked={motionReduced} onChange={(event) => updateMotion(event.target.checked)}/><span/><em>{motionReduced ? 'On' : 'Off'}</em></label></div>
              <div className="st-settings-inline-status"><WorkspaceIcon name="info" size={14}/> This preference is saved locally in this browser.</div>
            </section>
          </>}

          {activeSection === 'notifications' && <section className="st-account-card st-settings-panel">
            <SectionHeading eyebrow="NOTIFICATION PREFERENCES" title="Choose what reaches you" description="Control the in-app updates delivered to your SynTrace account." icon="bell"/>
            {notificationStatus === 'loading' && <div className="st-settings-state"><span className="st-settings-spinner"/> Loading notification preferences…</div>}
            {notificationStatus === 'error' && <div className="st-settings-error" role="alert"><span>{notificationError}</span><button type="button" className="st-account-secondary" onClick={loadNotifications}>Try again</button></div>}
            {notificationStatus === 'ready' && <>
              <div className="st-settings-notification-list">{notificationItems.map((item) => <div className="st-settings-notification-row" key={item.type}><span className={`st-settings-notification-icon st-settings-notification-icon--${item.type}`}><WorkspaceIcon name={item.type === 'jira' ? 'tasks' : item.type === 'github' ? 'link' : 'spark'} size={17}/></span><div><strong>{item.label}</strong><small>{item.type === 'jira' ? 'Issue changes, assignments and project activity.' : item.type === 'github' ? 'Repository, pull request and code activity.' : 'Important SynTrace account and workspace updates.'}</small></div><label className="st-switch"><input type="checkbox" checked={Boolean(item.inApp)} disabled={item.locked} onChange={(event) => toggleNotification(item.type, event.target.checked)}/><span/><em>{item.inApp ? 'On' : 'Off'}</em></label></div>)}</div>
              <div className="st-settings-actions"><span className="st-settings-feedback" role="status">{notificationMessage}</span><button type="button" className="st-account-primary" onClick={saveNotifications} disabled={notificationSaving}>{notificationSaving ? 'Saving preferences…' : 'Save preferences'} <WorkspaceIcon name="arrow" size={14}/></button></div>
            </>}
            <div className="st-settings-inline-status"><WorkspaceIcon name="info" size={14}/> Notification preferences are saved to your SynTrace account.</div>
          </section>}

          {activeSection === 'security' && <>
            <section className="st-account-card st-settings-panel">
              <SectionHeading eyebrow="SIGN-IN SECURITY" title="Protect your account" description="Manage the security controls currently available for your SynTrace login." icon="check"/>
              <div className="st-security-overview"><span className="st-security-overview__icon"><WorkspaceIcon name="check" size={19}/></span><div><strong>Authenticated session</strong><small>{user?.email || 'Signed-in account'} · {roles.join(', ') || user?.role || 'Workspace member'}</small></div><span className="st-security-pill"><i/> Active</span></div>
              <div className="st-settings-security-row"><div><span className="st-settings-security-row__icon"><WorkspaceIcon name="check" size={17}/></span><div><strong>Password</strong><small>Use the account recovery flow to verify your identity and set a new password.</small></div></div><button type="button" className="st-account-secondary" onClick={() => navigate('/forgot-password')}>Reset password <WorkspaceIcon name="arrow" size={14}/></button></div>
              <div className="st-settings-security-row"><div><span className="st-settings-security-row__icon"><WorkspaceIcon name="logout" size={17}/></span><div><strong>Current browser session</strong><small>Sign out of this browser. The current API does not expose a multi-device session list.</small></div></div><button type="button" className="st-account-danger" onClick={onSignOut}><WorkspaceIcon name="logout" size={15}/> Sign out</button></div>
            </section>
            <section className="st-account-card st-settings-panel st-settings-info-panel"><WorkspaceIcon name="info" size={17}/><div><strong>Session management</strong><p>SynTrace currently exposes password recovery and sign-out for this session. It does not provide controls to view or remotely revoke other devices from this screen.</p></div></section>
          </>}

          {activeSection === 'privacy' && <>
            <section className="st-account-card st-settings-panel">
              <SectionHeading eyebrow="PROFILE DATA" title="Your account information" description="Understand which account details can currently be managed from SynTrace." icon="info"/>
              <div className="st-settings-privacy-row"><span className="st-settings-privacy-row__icon"><WorkspaceIcon name="users" size={17}/></span><div><strong>Personal information</strong><small>Your first name, last name and phone number can be updated from your profile.</small></div><button type="button" className="st-account-secondary" onClick={onOpenProfile}>Open profile <WorkspaceIcon name="arrow" size={13}/></button></div>
              <div className="st-settings-privacy-row"><span className="st-settings-privacy-row__icon"><WorkspaceIcon name="info" size={17}/></span><div><strong>Email address</strong><small>{user?.email || 'Email not available'} · managed by your account identity.</small></div><span className="st-settings-readonly">Read only</span></div>
              <div className="st-settings-privacy-row"><span className="st-settings-privacy-row__icon"><WorkspaceIcon name="grid" size={17}/></span><div><strong>Organization access</strong><small>Company membership and permissions are managed by your workspace administrator.</small></div><span className="st-settings-readonly">Managed by admin</span></div>
            </section>
            <section className="st-account-card st-settings-panel st-settings-info-panel"><WorkspaceIcon name="info" size={17}/><div><strong>Profile photo storage</strong><p>Your profile photo is stored in this browser only. Photo upload to the SynTrace server is not available through the current API.</p></div></section>
          </>}
        </div>
      </div>
      <p className="st-settings-footnote">Changes are saved according to the capability shown in each section. We do not display controls that are not supported by the current account services.</p>
    </div>
  );
}
