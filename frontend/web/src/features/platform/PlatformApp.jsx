import { useCallback, useEffect, useRef, useState } from 'react';
import { navigate } from '../../router/router.jsx';
import ThemeToggle from '../../components/common/ThemeToggle.jsx';
import { EmptyState, ErrorState, ForbiddenState, LoadingState } from '../../components/common/StateViews.jsx';
import { classifyError, errorMessage, isSilentError } from '../../lib/errors.js';
import useResource from '../traceability/useResource.js';
import { platformSession } from './platformSession.js';
import * as api from './platformService.js';
import '../shared/workflow.css';
import '../traceability/traceability.css';

const IDLE_LIMIT_MS = 15 * 60 * 1000;

function Login({ onDone }) {
  const [form, setForm] = useState({ email: '', password: '', mfaCode: '' });
  const [step, setStep] = useState('credentials');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const submit = async (event) => {
    event.preventDefault(); setBusy(true); setError('');
    try {
      const result = await api.platformLogin({ email: form.email.trim().toLowerCase(), password: form.password, mfaCode: step === 'mfa' ? form.mfaCode.trim() : '' });
      if (result.mfaRequired) { setStep('mfa'); setForm((current) => ({ ...current, mfaCode: '' })); }
      else { setForm({ email: '', password: '', mfaCode: '' }); onDone(); } // credentials leave memory as soon as the session exists
    } catch (caught) { setError(caught?.status === 429 ? 'Too many attempts. Wait before trying again.' : step === 'mfa' ? 'The verification code was not accepted.' : 'Sign-in failed. Check your credentials.'); setForm((current) => ({ ...current, password: step === 'mfa' ? current.password : '', mfaCode: '' })); }
    finally { setBusy(false); }
  };
  return (
    <main className="st-pa-login"><form className="st-wf-dialog" onSubmit={submit} autoComplete="off">
      <header><div><span className="st-section-label">SYNTRACE PLATFORM</span><h2>Platform administration</h2><p>Restricted area for SynTrace platform operators. This is separate from organization workspaces.</p></div></header>
      {error && <div className="st-wf-banner st-wf-banner--error" role="alert">{error}</div>}
      {step === 'credentials' ? <>
        <label className="st-wf-field">Operator email<input type="text" inputMode="email" autoComplete="username" value={form.email} onChange={(e) => setForm({ ...form, email: e.target.value })} required/></label>
        <label className="st-wf-field">Password<input type="password" autoComplete="current-password" maxLength={128} value={form.password} onChange={(e) => setForm({ ...form, password: e.target.value })} required/></label></> : <>
        <p>Enter the verification code from your authenticator app.</p>
        <label className="st-wf-field">Verification code<input type="text" inputMode="numeric" autoComplete="one-time-code" maxLength={10} value={form.mfaCode} onChange={(e) => setForm({ ...form, mfaCode: e.target.value.replace(/\s/g, '') })} required autoFocus/></label></>}
      <div className="st-wf-row"><button type="submit" className="st-wf-button st-wf-button--primary" disabled={busy}>{busy ? 'Verifying…' : step === 'mfa' ? 'Verify' : 'Continue'}</button>{step === 'mfa' && <button type="button" className="st-wf-button" onClick={() => { setStep('credentials'); setForm({ email: form.email, password: '', mfaCode: '' }); }}>Back</button>}<button type="button" className="st-wf-button" onClick={() => navigate('/')}>Leave</button></div>
    </form></main>
  );
}

function StatusDialog({ org, onClose, onDone }) {
  const target = org.status === 'suspended' ? 'active' : 'suspended';
  const [reason, setReason] = useState('');
  const [typed, setTyped] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const ready = reason.trim().length >= 5 && typed.trim() === org.name;
  const submit = async () => {
    setBusy(true); setError('');
    try { await api.setOrganizationStatus(org.id, { status: target, reason: reason.trim(), revision: org.revision }); onDone(); }
    catch (caught) { setError(classifyError(caught) === 'conflict' ? 'The organization changed. Close this dialog and review the latest state.' : errorMessage(caught)); }
    finally { setBusy(false); }
  };
  return (
    <div className="st-wf-overlay" role="presentation"><section className="st-wf-dialog" role="alertdialog" aria-modal="true" aria-labelledby="st-pa-status-title">
      <header><div><h2 id="st-pa-status-title">{target === 'suspended' ? 'Suspend' : 'Reactivate'} “{org.name}”?</h2><p>{target === 'suspended' ? 'Members lose access immediately and their sessions are revoked. Data is kept.' : 'Members regain access with their existing roles.'}</p></div></header>
      {error && <div className="st-wf-banner st-wf-banner--error" role="alert">{error}</div>}
      <label className="st-wf-field">Reason (recorded in the audit log)<textarea dir="auto" rows={2} maxLength={500} value={reason} onChange={(e) => setReason(e.target.value)}/></label>
      <label className="st-wf-field">Type the organization name to confirm<input type="text" dir="auto" value={typed} onChange={(e) => setTyped(e.target.value)} autoComplete="off"/></label>
      <div className="st-wf-row"><button type="button" className={`st-wf-button ${target === 'suspended' ? 'st-wf-button--danger' : 'st-wf-button--primary'}`} disabled={!ready || busy} onClick={submit}>{busy ? 'Working…' : target === 'suspended' ? 'Suspend organization' : 'Reactivate organization'}</button><button type="button" className="st-wf-button" onClick={onClose} disabled={busy}>Cancel</button></div>
    </section></div>
  );
}

function Organizations() {
  const [filters, setFilters] = useState({ q: '', status: '', page: 1 });
  const [selected, setSelected] = useState('');
  const [dialog, setDialog] = useState(null);
  const list = useResource(() => api.listOrganizations(filters), [filters.q, filters.status, filters.page]);
  const detail = useResource(() => (selected ? api.getOrganization(selected) : Promise.resolve(null)), [selected]);
  const pages = list.data ? Math.max(1, Math.ceil(list.data.total / (list.data.pageSize || 25))) : 1;
  return (
    <div className="st-tr-grid">
      <div className="st-wf-row"><label className="st-wf-field">Search<input type="search" value={filters.q} onChange={(e) => setFilters({ ...filters, q: e.target.value, page: 1 })} placeholder="Organization name"/></label>
        <label className="st-wf-field">Status<select value={filters.status} onChange={(e) => setFilters({ ...filters, status: e.target.value, page: 1 })}><option value="">All</option><option value="active">Active</option><option value="suspended">Suspended</option></select></label></div>
      <div className={selected ? 'st-tr-graph' : ''}>
        <div>
          {list.status === 'loading' ? <LoadingState/> : list.status === 'forbidden' ? <ForbiddenState message="Your platform account cannot list organizations."/> : list.status === 'error' ? <ErrorState error={list.error} onRetry={list.reload}/> : !list.data?.items.length ? <EmptyState title="No organizations found"/> : <>
            <ul className="st-tr-list st-tr-catalog">{list.data.items.map((o) => <li key={o.id}><button type="button" className="st-tr-row" onClick={() => setSelected(o.id)}><strong dir="auto">{o.name}</strong><span>{o.employees} members · {o.projects} projects</span><span className={`st-tr-pill ${o.status === 'suspended' ? 'is-bad' : 'is-ok'}`}>{o.status}</span></button></li>)}</ul>
            <nav className="st-tr-pager" aria-label="Pagination"><button type="button" className="st-state__button" disabled={filters.page <= 1} onClick={() => setFilters({ ...filters, page: filters.page - 1 })}>Previous</button><span>Page {filters.page} of {pages} · {list.data.total} total</span><button type="button" className="st-state__button" disabled={filters.page >= pages} onClick={() => setFilters({ ...filters, page: filters.page + 1 })}>Next</button></nav></>}
        </div>
        {selected && <aside className="st-tr-graph__details" aria-label="Organization details"><button type="button" className="st-state__button" onClick={() => setSelected('')}>Close</button>
          {detail.status === 'loading' && <LoadingState/>}{detail.status === 'error' && <ErrorState error={detail.error} onRetry={detail.reload}/>}{detail.status === 'notFound' && <EmptyState title="Not found"/>}
          {detail.status === 'ready' && detail.data && <><h4 dir="auto">{detail.data.name}</h4><p>Status: <strong>{detail.data.status}</strong></p><p>Manager: <span dir="ltr">{detail.data.manager || '—'}</span></p><p>{detail.data.employees} members · {detail.data.projects} projects</p>{detail.data.suspendedReason && <p dir="auto">Reason: {detail.data.suspendedReason}</p>}<button type="button" className={`st-wf-button ${detail.data.status === 'suspended' ? 'st-wf-button--primary' : 'st-wf-button--danger'}`} onClick={() => setDialog(detail.data)}>{detail.data.status === 'suspended' ? 'Reactivate…' : 'Suspend…'}</button></>}</aside>}
      </div>
      {dialog && <StatusDialog org={dialog} onClose={() => setDialog(null)} onDone={() => { setDialog(null); list.reload(); detail.reload(); }}/>}
    </div>
  );
}

function Audit() {
  const [cursor, setCursor] = useState('');
  const [rows, setRows] = useState([]);
  const r = useResource(async () => { const page = await api.listPlatformAudit({ cursor }); setRows((current) => (cursor ? [...current, ...page.items] : page.items)); return page; }, [cursor]);
  if (r.status === 'loading' && !rows.length) return <LoadingState/>;
  if (r.status === 'forbidden') return <ForbiddenState message="Your platform account cannot read the audit history."/>;
  if (r.status === 'error' && !rows.length) return <ErrorState error={r.error} onRetry={r.reload}/>;
  if (!rows.length) return <EmptyState title="No audit entries"/>;
  return <div className="st-tr-grid"><ul className="st-tr-list">{rows.map((a) => <li key={a.id || `${a.at}${a.action}`}><strong>{a.action}</strong><span dir="auto">{a.detail}</span><small dir="ltr">{a.actor} → {a.target}</small><small>{a.at && new Date(a.at).toLocaleString()}</small></li>)}</ul>{r.data?.nextCursor && <button type="button" className="st-state__button" onClick={() => setCursor(r.data.nextCursor)}>Load older</button>}</div>;
}

export default function PlatformApp() {
  const [active, setActive] = useState(platformSession.isActive());
  const [me, setMe] = useState(null);
  const [tab, setTab] = useState('organizations');
  const [loadingMe, setLoadingMe] = useState(false);
  const idleTimer = useRef(null);

  useEffect(() => platformSession.subscribe(() => { setActive(platformSession.isActive()); if (!platformSession.isActive()) setMe(null); }), []);
  const signOut = useCallback(async () => { try { await api.platformLogout(); } catch { /* the local session is cleared regardless */ } }, []);

  useEffect(() => {
    if (!active) return undefined;
    setLoadingMe(true);
    api.platformMe().then(setMe).catch((error) => { if (!isSilentError(error)) platformSession.clear(); }).finally(() => setLoadingMe(false));
    const reset = () => { window.clearTimeout(idleTimer.current); idleTimer.current = window.setTimeout(signOut, IDLE_LIMIT_MS); };
    const events = ['pointerdown', 'keydown', 'visibilitychange'];
    events.forEach((name) => window.addEventListener(name, reset)); reset();
    return () => { events.forEach((name) => window.removeEventListener(name, reset)); window.clearTimeout(idleTimer.current); };
  }, [active, signOut]);

  if (!active) return <Login onDone={() => setActive(true)}/>;
  return (
    <main className="st-tr st-pa">
      <header className="st-tr-head"><div><span className="st-eyebrow">PLATFORM ADMINISTRATION</span><h1>SynTrace platform</h1><p>{loadingMe ? 'Verifying operator…' : me ? <>Signed in as <span dir="ltr">{me.email}</span>{me.mfaEnabled === false && ' · MFA not enabled'}</> : 'Operator session'}. This console is isolated from organization workspaces.</p></div>
        <div className="st-wf-row"><ThemeToggle className="st-theme-toggle"/><div className="st-notif-tabs" role="tablist" aria-label="Platform sections">{[['organizations', 'Organizations'], ['audit', 'Audit']].map(([k, label]) => <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? 'is-active' : ''} onClick={() => setTab(k)}>{label}</button>)}</div><button type="button" className="st-wf-button" onClick={signOut}>Sign out</button></div></header>
      {tab === 'organizations' ? <Organizations/> : <Audit/>}
    </main>
  );
}
