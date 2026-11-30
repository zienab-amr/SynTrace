import { useEffect, useState } from 'react';
import './workspace-dialog.css';

const initialValues = {
  clientName: '', email: '', phoneNumber: '',
  name: '', clientId: '', description: '',
  title: '', text: '', projectId: '', meetingMode: 'Online', meetingSourceType: 'ManualNotes', meetingAt: '',
  firstName: '', lastName: '', employeeEmail: '', employeePhone: '', password: '', roleId: '',
  clientStatus: '0', projectStatus: '0',
};

const CLIENT_STATUSES = ['Active', 'Archived', 'Blocked'];
const PROJECT_STATUSES = ['Not Started', 'In Progress', 'On Hold', 'Completed', 'Cancelled', 'Archived'];

function statusIndex(value, labels, fallback = '') {
  if (Number.isInteger(value) && value >= 0 && value < labels.length) return String(value);
  if (typeof value === 'string') {
    const normalized = value.replace(/[ _-]/g, '').toLowerCase();
    const index = labels.findIndex((label) => label.replace(/[ _-]/g, '').toLowerCase() === normalized);
    if (index >= 0) return String(index);
    if (/^\d+$/.test(value) && Number(value) < labels.length) return String(Number(value));
  }
  return String(fallback);
}

function valuesFor(mode, record) {
  if (!record) return initialValues;
  const value = (camel, pascal, fallback = '') => record?.[camel] ?? record?.[pascal] ?? fallback;
  if (mode === 'clientEdit') return { ...initialValues, clientName: value('clientName', 'ClientName'), email: value('email', 'Email'), phoneNumber: value('phoneNumber', 'PhoneNumber'), clientStatus: statusIndex(value('status', 'Status', null), CLIENT_STATUSES, '') };
  if (mode === 'projectEdit') return { ...initialValues, name: value('projectName', 'ProjectName', value('name', 'Name')), description: value('description', 'Description'), projectStatus: statusIndex(value('projectStatus', 'ProjectStatus', value('status', 'Status', null)), PROJECT_STATUSES, '') };
  return initialValues;
}

export default function WorkspaceCreateDialog({ mode, clients = [], projects = [], roles = [], initialRecord = null, busy = false, onClose, onSubmit }) {
  const [values, setValues] = useState(() => valuesFor(mode, initialRecord));
  const [error, setError] = useState('');
  const set = (key, value) => setValues((current) => ({ ...current, [key]: value }));

  useEffect(() => {
    const onKeyDown = (event) => { if (event.key === 'Escape' && !busy) onClose(); };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [busy, onClose]);

  const submit = async (event) => {
    event.preventDefault();
    setError('');
    try { await onSubmit(values); }
    catch (cause) { setError(cause?.data?.detail || cause?.data?.message || cause?.message || 'The request could not be completed.'); }
  };

  const headings = {
    project: ['New project', 'Create a company-scoped project record.'],
    projectEdit: ['Edit project', 'Update the project details and lifecycle status.'],
    client: ['New client', 'Add a client to your company workspace.'],
    clientEdit: ['Edit client', 'Update the client contact information and status.'],
    meeting: ['New meeting note', 'Save the original meeting content for knowledge extraction.'],
    employee: ['Add employee', 'Create a company employee account and assign an existing role.'],
  };
  const [title, description] = headings[mode] || headings.project;

  return (
    <div className="st-dialog-backdrop" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget && !busy) onClose(); }}>
      <section className="st-dialog" role="dialog" aria-modal="true" aria-labelledby="st-dialog-title">
        <header className="st-dialog__header">
          <div><span className="st-section-label">WORKSPACE ACTION</span><h2 id="st-dialog-title">{title}</h2><p>{description}</p></div>
          <button type="button" className="st-dialog__close" onClick={onClose} disabled={busy} aria-label="Close dialog">×</button>
        </header>
        <form className="st-dialog__form" onSubmit={submit}>
          {mode === 'employee' && <>
            <div className="st-dialog__row"><label>First name<input required maxLength={100} value={values.firstName} onChange={(event) => set('firstName', event.target.value)} autoFocus/></label><label>Last name<input required maxLength={100} value={values.lastName} onChange={(event) => set('lastName', event.target.value)}/></label></div>
            <label>Work email<input required type="email" maxLength={256} value={values.employeeEmail} onChange={(event) => set('employeeEmail', event.target.value)} placeholder="name@company.com"/></label>
            <div className="st-dialog__row"><label>Phone <span>Optional</span><input type="tel" maxLength={40} value={values.employeePhone} onChange={(event) => set('employeePhone', event.target.value)} /></label><label>Initial password<input required type="password" minLength={8} maxLength={128} value={values.password} onChange={(event) => set('password', event.target.value)} autoComplete="new-password"/></label></div>
            <label>Role<select required value={values.roleId} onChange={(event) => set('roleId', event.target.value)}><option value="">Select a role</option>{roles.map((role) => { const id = role.id ?? role.Id; const name = role.name ?? role.Name ?? id; return <option key={id} value={id}>{name}</option>; })}</select></label>
            {!roles.length && <p className="st-dialog__hint">No roles are available. Refresh the workspace or check your Admin permissions.</p>}
          </>}
          {(mode === 'client' || mode === 'clientEdit') && <>
            <label>Client name<input required maxLength={200} value={values.clientName} onChange={(event) => set('clientName', event.target.value)} placeholder="e.g. Atlas Software" autoFocus/></label>
            <div className="st-dialog__row"><label>Email <span>Optional</span><input type="email" maxLength={254} value={values.email} onChange={(event) => set('email', event.target.value)} placeholder="contact@company.com"/></label><label>Phone <span>Optional</span><input type="tel" maxLength={50} value={values.phoneNumber} onChange={(event) => set('phoneNumber', event.target.value)} placeholder="+20 ..."/></label></div>
            <label>Client status<select required value={values.clientStatus} onChange={(event) => set('clientStatus', event.target.value)}><option value="" disabled>Select a status</option>{CLIENT_STATUSES.map((status, index) => <option key={status} value={index}>{status}</option>)}</select></label>
          </>}
          {(mode === 'project' || mode === 'projectEdit') && <>
            <label>Project name<input required maxLength={200} value={values.name} onChange={(event) => set('name', event.target.value)} placeholder="e.g. ERP Platform" autoFocus/></label>
            {mode === 'project' && <label>Client<select required value={values.clientId} onChange={(event) => set('clientId', event.target.value)}><option value="">Select a client</option>{clients.map((client) => { const id = client.clientId ?? client.ClientId ?? client.id ?? client.Id; const name = client.clientName ?? client.ClientName ?? client.name ?? client.Name ?? id; return <option key={id} value={id}>{name}</option>; })}</select></label>}
            <label>Description <span>Optional</span><textarea rows="3" maxLength={4000} value={values.description} onChange={(event) => set('description', event.target.value)} placeholder="What is this project about?"/></label>
            {mode === 'projectEdit' && <label>Project status<select required value={values.projectStatus} onChange={(event) => set('projectStatus', event.target.value)}><option value="" disabled>Select a status</option>{PROJECT_STATUSES.map((status, index) => <option key={status} value={index}>{status}</option>)}</select></label>}
            {mode === 'project' && !clients.length && <p className="st-dialog__hint">Create a client first. The Projects API requires a valid client ID.</p>}
          </>}
          {mode === 'meeting' && <>
            <label>Meeting title<input required maxLength={200} value={values.title} onChange={(event) => set('title', event.target.value)} placeholder="e.g. Sprint planning" autoFocus/></label>
            <div className="st-dialog__row"><label>Client<select required value={values.clientId} onChange={(event) => { set('clientId', event.target.value); set('projectId', ''); }}><option value="">Select a client</option>{clients.map((client) => { const id = client.clientId ?? client.ClientId ?? client.id ?? client.Id; const name = client.clientName ?? client.ClientName ?? client.name ?? client.Name ?? id; return <option key={id} value={id}>{name}</option>; })}</select></label><label>Project<select value={values.projectId} onChange={(event) => set('projectId', event.target.value)}><option value="">Select a project</option>{projects.filter((project) => String(project.clientId ?? project.ClientId) === values.clientId).map((project) => { const id = project.projectId ?? project.ProjectId ?? project.id ?? project.Id; const name = project.projectName ?? project.ProjectName ?? project.name ?? project.Name ?? id; return <option key={id} value={id}>{name}</option>; })}</select></label></div>
            <div className="st-dialog__row"><label>Meeting type<select value={values.meetingMode} onChange={(event) => set('meetingMode', event.target.value)}><option value="Online">Online</option><option value="InPerson">In person</option></select></label><label>Content input type<select value={values.meetingSourceType} onChange={(event) => set('meetingSourceType', event.target.value)}><option value="ManualNotes">Manual notes</option><option value="Transcript">Transcript</option><option value="LiveTranscript" disabled title="Only generated by the Live Meeting Agent">Live transcript · Live Agent only</option></select></label></div><label>Meeting date<input type="datetime-local" required value={values.meetingAt} onChange={(event) => set('meetingAt', event.target.value)}/></label>
            <label>Original meeting notes<textarea required rows="6" maxLength={256000} value={values.text} onChange={(event) => set('text', event.target.value)} placeholder="Paste the original meeting notes or transcript…"/></label>
            <p className="st-dialog__hint">The meeting mode (Online / In person) is independent from the content input type. Live transcript is reserved for content produced by the Live Meeting Agent.</p>
          </>}
          {error && <div className="st-dialog__error" role="alert">{error}</div>}
          <footer className="st-dialog__footer"><button type="button" className="st-dialog__cancel" onClick={onClose} disabled={busy}>Cancel</button><button type="submit" className="st-dialog__submit" disabled={busy || (mode === 'project' && !clients.length) || (mode === 'meeting' && (!clients.length || !projects.length)) || (mode === 'employee' && !roles.length)}>{busy ? 'Saving…' : mode === 'meeting' ? 'Save meeting note' : mode === 'clientEdit' ? 'Save client' : mode === 'client' ? 'Create client' : mode === 'projectEdit' ? 'Save project' : mode === 'employee' ? 'Create employee' : 'Create project'}</button></footer>
        </form>
      </section>
    </div>
  );
}
