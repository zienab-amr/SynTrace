import { useEffect, useState } from 'react';
import { LoadingState } from '../../components/common/StateViews.jsx';
import { errorMessage } from '../../lib/errors.js';
import { sessionScope } from '../../lib/sessionScope.js';
import useResource from '../traceability/useResource.js';
import { finishOnboarding, getOnboarding, saveOnboardingProgress } from './onboardingService.js';
import './onboarding.css';

const STEP_META = [
  ['Organization', 'Confirm the organization profile.'],
  ['Team', 'Add the people who will work in SynTrace.'],
  ['Project', 'Create a project to organize delivery work.'],
  ['Jira', 'Connect Jira if your team uses it.'],
  ['GitHub', 'Connect GitHub if repository evidence is needed.'],
];

export default function OnboardingPanel({ onNavigate, permissions = {} }) {
  const resource = useResource(getOnboarding, []);
  const [form, setForm] = useState({ currentStep: 0, industry: '', teamSize: '' });
  const [busy, setBusy] = useState('');
  const [message, setMessage] = useState('');
  useEffect(() => {
    if (resource.data) setForm({
      currentStep: resource.data.currentStep,
      industry: resource.data.industry || '',
      teamSize: resource.data.teamSize || '',
    });
  }, [resource.data]);
  useEffect(() => sessionScope.registerCache(() => {
    setForm({ currentStep: 0, industry: '', teamSize: '' });
    setMessage('');
  }), []);

  if (resource.status === 'loading') return <div className="st-onboarding st-onboarding--loading"><LoadingState label="Loading organization setup…"/></div>;
  if (resource.status === 'forbidden' || resource.status === 'notFound' || resource.status === 'error') return null;
  const data = resource.data;
  if (!data || data.isFinished) return null;

  const readiness = [
    { key: 'organizationRegistered', label: 'Organization registered', ready: data.readiness.organizationRegistered },
    { key: 'teamCreated', label: 'Team created', ready: data.readiness.teamCreated, allowed: permissions.canCreateEmployee, view: 'team' },
    { key: 'projectCreated', label: 'Project created', ready: data.readiness.projectCreated, allowed: permissions.canCreateProject, view: 'projects' },
    { key: 'jiraConnected', label: 'Jira connected', ready: data.readiness.jiraConnected, allowed: permissions.canManageJira, view: 'integrations' },
    { key: 'gitHubConnected', label: 'GitHub connected', ready: data.readiness.gitHubConnected, allowed: permissions.canManageGitHub, view: 'integrations' },
  ];
  const save = async () => {
    setBusy('save'); setMessage('');
    try {
      const updated = await saveOnboardingProgress({
        revision: data.revision,
        currentStep: Math.min(4, Math.max(0, Number(form.currentStep) || 0)),
        industry: form.industry.trim() || null,
        teamSize: form.teamSize.trim() || null,
      });
      setMessage('Setup progress saved by the server.');
      await resource.reload();
      setForm({ currentStep: updated.currentStep, industry: updated.industry || '', teamSize: updated.teamSize || '' });
    } catch (error) {
      if (error?.status === 409) {
        setMessage('Setup changed elsewhere (409). Latest server progress was reloaded; review it before saving again.');
        await resource.reload();
      } else setMessage(errorMessage(error, 'Setup progress could not be saved.'));
    } finally { setBusy(''); }
  };
  const finish = async (status) => {
    const label = status === 'completed' ? 'complete' : 'dismiss';
    if (!window.confirm(status === 'completed'
      ? 'Mark organization onboarding as completed? This records the wizard outcome; it does not create missing team, project or integrations.'
      : 'Dismiss organization onboarding? This is a terminal choice for this organization.')) return;
    setBusy(label); setMessage('');
    try {
      await finishOnboarding({ revision: data.revision, status });
      await resource.reload();
    } catch (error) {
      if (error?.status === 409) {
        setMessage('Setup changed elsewhere (409). Latest server progress was reloaded; review it before trying again.');
        await resource.reload();
      } else setMessage(errorMessage(error, 'Onboarding status could not be updated.'));
    } finally { setBusy(''); }
  };

  return <section className="st-onboarding" aria-labelledby="st-onboarding-title">
    <div className="st-onboarding-head"><div><span className="st-eyebrow">ORGANIZATION SETUP</span><h2 id="st-onboarding-title">Get {data.organizationName || 'your organization'} ready</h2><p>Progress and completion are stored by the backend. Readiness below reflects actual organization resources.</p></div><span className="st-onboarding-step">Step {data.currentStep + 1} / {data.totalSteps}</span></div>
    <div className="st-onboarding-grid">
      <div className="st-onboarding-checklist">{readiness.map((item) => <div className="st-onboarding-item" key={item.key}><span className={item.ready ? 'is-ready' : 'is-pending'}>{item.ready ? '✓' : '○'}</span><div><strong>{item.label}</strong><small>{item.ready ? 'Confirmed by backend' : 'Not configured yet'}</small></div>{!item.ready && item.allowed && <button type="button" onClick={() => onNavigate(item.view)}>Open</button>}</div>)}</div>
      <div className="st-onboarding-form"><label>Industry<input maxLength={120} value={form.industry} onChange={(event) => setForm({ ...form, industry: event.target.value })} placeholder="e.g. Software"/></label><label>Team size<input maxLength={32} value={form.teamSize} onChange={(event) => setForm({ ...form, teamSize: event.target.value })} placeholder="e.g. 10–50"/></label><label>Current step<select value={form.currentStep} onChange={(event) => setForm({ ...form, currentStep: Number(event.target.value) })}>{Array.from({ length: data.totalSteps }, (_, index) => <option key={index} value={index}>{index + 1}. {STEP_META[index]?.[0] || `Step ${index + 1}`}</option>)}</select></label><button type="button" className="st-wf-button st-wf-button--primary" onClick={save} disabled={Boolean(busy)}>{busy === 'save' ? 'Saving…' : 'Save progress'}</button></div>
    </div>
    {message && <div className="st-wf-banner" role="status">{message}</div>}
    <footer className="st-onboarding-footer"><small>Completing this wizard records your choice only. It does not claim that optional resources were created.</small><div><button type="button" className="st-wf-button" onClick={() => finish('dismissed')} disabled={Boolean(busy)}>Dismiss setup</button><button type="button" className="st-wf-button st-wf-button--primary" onClick={() => finish('completed')} disabled={Boolean(busy)}>Complete setup</button></div></footer>
  </section>;
}
