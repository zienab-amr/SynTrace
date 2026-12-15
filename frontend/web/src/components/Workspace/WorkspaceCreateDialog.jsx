import { useEffect, useState } from 'react';
import { getGitHubRepositories, getJiraProjectOptions } from '../../services/workspaceService.js';
import './workspace-dialog.css';

const initialValues = {
  clientName: '', email: '', phoneNumber: '',
  name: '', clientId: '', description: '',
  title: '', text: '', projectId: '', meetingMode: 'Online', meetingSourceType: 'ManualNotes', meetingAt: '', expectedVersion: 1,
  participants: '', draftPoint: '', draftPointType: 'note', discussionPoints: [], file: null,
  firstName: '', lastName: '', employeeEmail: '', employeePhone: '', password: '', roleIds: [],
  clientStatus: '0', projectStatus: '0',
  team: [], teamDraftEmployee: '', teamDraftRole: 'Member', jiraProjectId: '', githubRepositoryId: '',
};

const PROJECT_MEMBER_ROLES = [['Member', 'Member'], ['ProductOwner', 'Product Owner'], ['ProjectManager', 'Project Manager']];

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

function valueOf(record, camel, pascal, fallback = '') { return record?.[camel] ?? record?.[pascal] ?? fallback; }

function valuesFor(mode, record) {
  if (!record) return initialValues;
  const value = (camel, pascal, fallback = '') => record?.[camel] ?? record?.[pascal] ?? fallback;
  if (mode === 'clientEdit') return { ...initialValues, clientName: value('clientName', 'ClientName'), email: value('email', 'Email'), phoneNumber: value('phoneNumber', 'PhoneNumber'), clientStatus: statusIndex(value('status', 'Status', null), CLIENT_STATUSES, '') };
  if (mode === 'projectEdit') return { ...initialValues, name: value('projectName', 'ProjectName', value('name', 'Name')), description: value('description', 'Description'), projectStatus: statusIndex(value('projectStatus', 'ProjectStatus', value('status', 'Status', null)), PROJECT_STATUSES, '') };
  if (mode === 'meetingVersion') {
    const source = record?.source ?? record?.Source ?? record;
    const meetingAt = record?.meetingAt ?? record?.MeetingAt ?? source?.meetingAt ?? source?.MeetingAt;
    return { ...initialValues, expectedVersion: Number(valueOf(source, 'version', 'Version', 1)), title: valueOf(source, 'title', 'Title', ''), text: record?.sourceText ?? record?.SourceText ?? '', meetingMode: valueOf(source, 'meetingMode', 'MeetingMode', 'Online') || 'Online', meetingSourceType: valueOf(source, 'meetingSourceType', 'MeetingSourceType', 'ManualNotes') || 'ManualNotes', meetingAt: meetingAt ? localDateTimeValue(meetingAt) : localDateTimeNow() };
  }
  return initialValues;
}

function localDateTimeValue(value) {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return localDateTimeNow();
  const local = new Date(date.getTime() - date.getTimezoneOffset() * 60000);
  return local.toISOString().slice(0, 16);
}

function localDateTimeNow() {
  const date = new Date();
  const local = new Date(date.getTime() - date.getTimezoneOffset() * 60000);
  return local.toISOString().slice(0, 16);
}

function buildMeetingSourceText(values) {
  const sections = [];
  if (values.participants.trim()) sections.push(`Participants:\n${values.participants.trim()}`);
  if (values.discussionPoints.length) sections.push(`Key Discussion Points:\n${values.discussionPoints.map((point) => `- ${point.type[0].toUpperCase()}${point.type.slice(1)}: ${point.text}`).join('\n')}`);
  if (values.text.trim()) sections.push(`${values.meetingSourceType === 'Transcript' ? 'Meeting Transcript' : 'Meeting Notes'}:\n${values.text.trim()}`);
  return sections.join('\n\n');
}

export default function WorkspaceCreateDialog({ mode, clients = [], projects = [], roles = [], employees = [], canSetupTeam = false, canSetupJira = false, canSetupGitHub = false, initialRecord = null, busy = false, onClose: closeDialog, onSubmit }) {
  const [values, setValues] = useState(() => ({ ...valuesFor(mode, initialRecord), ...(mode === 'meeting' ? { meetingAt: localDateTimeNow() } : {}) }));
  const [error, setError] = useState('');
  const hasUnsaved = mode === 'meeting' && Boolean(values.title.trim() || values.text.trim() || values.participants.trim() || values.draftPoint.trim() || values.discussionPoints.length || values.file);
  const onClose = () => {
    if (hasUnsaved && !window.confirm('Discard this meeting note? Your unsaved changes will be lost.')) return;
    closeDialog();
  };
  const set = (key, value) => setValues((current) => ({ ...current, [key]: value }));
  // Optional project setup (team, Jira, GitHub) mirrors the mobile creation wizard; options load only when needed.
  const needsOptions = mode === 'project' && (canSetupJira || canSetupGitHub);
  const [setup, setSetup] = useState({ loading: needsOptions, jira: [], github: [], jiraNote: '', githubNote: '' });
  useEffect(() => {
    if (!needsOptions) return undefined;
    let active = true;
    const note = (cause, label) => (cause?.status === 409 || cause?.status === 403 ? `${label} is not connected for this company.` : `${label} options could not be loaded.`);
    Promise.allSettled([canSetupJira ? getJiraProjectOptions() : Promise.resolve([]), canSetupGitHub ? getGitHubRepositories() : Promise.resolve([])]).then(([jira, github]) => {
      if (!active) return;
      setSetup({
        loading: false,
        jira: jira.status === 'fulfilled' ? jira.value : [], github: github.status === 'fulfilled' ? github.value : [],
        jiraNote: jira.status === 'rejected' ? note(jira.reason, 'Jira') : '', githubNote: github.status === 'rejected' ? note(github.reason, 'GitHub') : '',
      });
    });
    return () => { active = false; };
  }, [needsOptions, canSetupJira, canSetupGitHub]);
  const addTeamMember = () => {
    if (!values.teamDraftEmployee) return;
    setValues((current) => ({
      ...current,
      team: [...current.team.filter((member) => member.employeeId !== current.teamDraftEmployee), { employeeId: current.teamDraftEmployee, role: current.teamDraftRole }],
      teamDraftEmployee: '',
    }));
  };
  const employeeLabel = (employee) => `${employee.firstName ?? employee.FirstName ?? ''} ${employee.lastName ?? employee.LastName ?? ''}`.trim() || (employee.email ?? employee.Email ?? 'Employee');
  const employeeId = (employee) => String(employee.id ?? employee.Id ?? '');

  useEffect(() => {
    const onKeyDown = (event) => { if (event.key === 'Escape' && !busy) onClose(); };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [busy, hasUnsaved]); // eslint-disable-line react-hooks/exhaustive-deps

  const submit = async (event) => {
    event.preventDefault();
    setError('');
    if (mode === 'employee' && (!values.roleIds.length || new Set(values.roleIds).size !== values.roleIds.length)) { setError('Select at least one distinct company role.'); return; }
    if (mode === 'meeting' && values.file) {
      const name = String(values.file.name || '').toLowerCase();
      if (!/\.(pdf|txt|md)$/.test(name)) { setError('Upload a PDF, TXT or Markdown file.'); return; }
      if (values.file.size > 5 * 1024 * 1024) { setError('The file must be 5 MiB or smaller.'); return; }
    }
    if ((mode === 'meeting' || mode === 'meetingVersion') && !values.text.trim() && !values.discussionPoints.length && !(mode === 'meeting' && values.file)) {
      setError('Add meeting notes, a transcript, a file, or at least one discussion point.');
      return;
    }
    const meetingPayload = mode === 'meeting' ? { ...values, text: buildMeetingSourceText(values) } : values;
    if (mode === 'meeting' && meetingPayload.text.length > 256000) {
      setError('The complete meeting source exceeds the 256,000 character limit. Shorten the notes or discussion points.');
      return;
    }
    try { await onSubmit(meetingPayload); }
    catch (cause) { setError(cause?.data?.detail || cause?.data?.message || cause?.message || 'The request could not be completed.'); }
  };

  const headings = {
    project: ['New project', 'Create a company-scoped project record.'],
    projectEdit: ['Edit project', 'Update the project details and lifecycle status.'],
    client: ['New client', 'Add a client to your company workspace.'],
    clientEdit: ['Edit client', 'Update the client contact information and status.'],
    meeting: ['New meeting note', 'Save the original meeting content for knowledge extraction.'],
    meetingVersion: ['Add a meeting version', 'Create a new source version without overwriting the previous meeting record.'],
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
            <fieldset className="st-dialog__role-picker"><legend>Assign one or more roles</legend>{roles.map((role) => { const id = String(role.id ?? role.Id); const name = role.name ?? role.Name ?? id; return <label key={id}><input type="checkbox" checked={values.roleIds.includes(id)} onChange={(event) => set('roleIds', event.target.checked ? [...values.roleIds, id] : values.roleIds.filter((value) => value !== id))}/>{name}</label>; })}</fieldset>
            {!roles.length && <p className="st-dialog__hint">No company roles are available. Create a role before adding an employee.</p>}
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
            {mode === 'project' && canSetupTeam && <>
              <div className="st-dialog__section-heading"><div><strong>Team</strong><span>Optional · assign people and their project roles now, or later from the project&apos;s Team dialog.</span></div></div>
              <div className="st-dialog__row">
                <label>Employee<select value={values.teamDraftEmployee} onChange={(event) => set('teamDraftEmployee', event.target.value)}><option value="">Choose an employee</option>{employees.map((employee) => <option key={employeeId(employee)} value={employeeId(employee)}>{employeeLabel(employee)}</option>)}</select></label>
                <label>Project role<select value={values.teamDraftRole} onChange={(event) => set('teamDraftRole', event.target.value)}>{PROJECT_MEMBER_ROLES.map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>
              </div>
              <button type="button" className="st-dialog__cancel" onClick={addTeamMember} disabled={!values.teamDraftEmployee}>Add to team</button>
              {values.team.length > 0 && <div className="st-dialog__point-list">{values.team.map((member) => {
                const employee = employees.find((item) => employeeId(item) === member.employeeId);
                return <div key={member.employeeId} style={{ display: 'flex', justifyContent: 'space-between', gap: 8 }}><span>{employee ? employeeLabel(employee) : member.employeeId} · {PROJECT_MEMBER_ROLES.find(([value]) => value === member.role)?.[1]}</span><button type="button" className="st-dialog__cancel" onClick={() => set('team', values.team.filter((item) => item.employeeId !== member.employeeId))} aria-label="Remove team member">Remove</button></div>;
              })}</div>}
            </>}
            {mode === 'project' && (canSetupJira || canSetupGitHub) && <>
              <div className="st-dialog__section-heading"><div><strong>Integrations</strong><span>Optional · you can skip these and connect tools later.</span></div></div>
              {setup.loading ? <p className="st-dialog__hint">Loading integration options…</p> : <div className="st-dialog__row">
                {canSetupJira && <label>Jira project<select value={values.jiraProjectId} onChange={(event) => set('jiraProjectId', event.target.value)} disabled={!setup.jira.length}><option value="">{setup.jira.length ? 'Not linked' : 'Unavailable'}</option>{setup.jira.map((option) => { const id = String(option.jiraProjectId ?? option.JiraProjectId ?? ''); return <option key={id} value={id}>{option.key ?? option.Key} · {option.name ?? option.Name}</option>; })}</select></label>}
                {canSetupGitHub && <label>GitHub repository<select value={values.githubRepositoryId} onChange={(event) => set('githubRepositoryId', event.target.value)} disabled={!setup.github.length}><option value="">{setup.github.length ? 'Not linked' : 'Unavailable'}</option>{setup.github.map((repo) => { const id = String(repo.repositoryId ?? repo.RepositoryId ?? ''); return <option key={id} value={id}>{repo.fullName ?? repo.FullName ?? id}</option>; })}</select></label>}
              </div>}
              {(setup.jiraNote || setup.githubNote) && <p className="st-dialog__hint">{[setup.jiraNote, setup.githubNote].filter(Boolean).join(' ')}</p>}
            </>}
          </>}
          {mode === 'meeting' && <>
            <label>Meeting title<input required maxLength={200} value={values.title} onChange={(event) => set('title', event.target.value)} placeholder="e.g. Sprint planning" autoFocus/></label>
            {!clients.length && <p className="st-dialog__hint">Create a client record first. Meeting notes are associated with a client in the Knowledge Sources API.</p>}
            <div className="st-dialog__row"><label>Client<select required value={values.clientId} onChange={(event) => { set('clientId', event.target.value); set('projectId', ''); }}><option value="">Select a client</option>{clients.map((client) => { const id = client.clientId ?? client.ClientId ?? client.id ?? client.Id; const name = client.clientName ?? client.ClientName ?? client.name ?? client.Name ?? id; return <option key={id} value={id}>{name}</option>; })}</select></label><label>Project <span>Optional</span><select value={values.projectId} onChange={(event) => set('projectId', event.target.value)}><option value="">No project selected</option>{projects.filter((project) => String(project.clientId ?? project.ClientId) === values.clientId).map((project) => { const id = project.projectId ?? project.ProjectId ?? project.id ?? project.Id; const name = project.projectName ?? project.ProjectName ?? project.name ?? project.Name ?? id; return <option key={id} value={id}>{name}</option>; })}</select></label></div>
            <div className="st-dialog__row"><label>Meeting type<select value={values.meetingMode} onChange={(event) => set('meetingMode', event.target.value)}><option value="Online">Online</option><option value="InPerson">In person</option></select></label><label>Content input type<select value={values.meetingSourceType} onChange={(event) => set('meetingSourceType', event.target.value)}><option value="ManualNotes">Manual notes</option><option value="Transcript">Transcript</option><option value="LiveTranscript" disabled title="Only generated by the Live Meeting Agent">Live transcript · Live Agent only</option></select></label></div>
            <label>Meeting date and time<input type="datetime-local" required value={values.meetingAt} onChange={(event) => set('meetingAt', event.target.value)}/></label>
            <label>Participants <span>Optional · separate names with commas</span><input maxLength={2000} value={values.participants} onChange={(event) => set('participants', event.target.value)} placeholder="e.g. Product owner, designer, engineering lead"/></label>
            <div className="st-dialog__section-heading"><div><strong>Discussion points</strong><span>Add decisions, actions and blockers as separate items.</span></div></div>
            <div className="st-dialog__row st-dialog__point-entry"><label>Type<select value={values.draftPointType} onChange={(event) => set('draftPointType', event.target.value)}><option value="note">Note</option><option value="decision">Decision</option><option value="action">Action item</option><option value="blocker">Blocker</option></select></label><label>Discussion point<input maxLength={2000} value={values.draftPoint} onChange={(event) => set('draftPoint', event.target.value)} placeholder="Add one clear point"/></label><button type="button" className="st-dialog__add-point" onClick={() => { const text = values.draftPoint.trim(); if (!text) return; setValues((current) => ({ ...current, discussionPoints: [...current.discussionPoints, { type: current.draftPointType, text }], draftPoint: '', draftPointType: 'note' })); }}>Add point</button></div>
            {!!values.discussionPoints.length && <div className="st-dialog__point-list">{values.discussionPoints.map((point, index) => <div key={`${point.type}-${index}`}><span><em>{point.type === 'action' ? 'ACTION' : point.type.toUpperCase()}</em>{point.text}</span><button type="button" aria-label={`Remove discussion point ${index + 1}`} onClick={() => set('discussionPoints', values.discussionPoints.filter((_, itemIndex) => itemIndex !== index))}>×</button></div>)}</div>}
            <label>{values.meetingSourceType === 'Transcript' ? 'Original transcript' : 'Original meeting notes'} <span>Optional when discussion points are added</span><textarea rows="6" maxLength={256000} value={values.text} onChange={(event) => set('text', event.target.value)} placeholder="Paste the original meeting notes or transcript…"/></label>
            <label>Or upload a file <span>Optional · PDF, TXT or MD up to 5 MiB</span><input type="file" accept=".pdf,.txt,.md,application/pdf,text/plain,text/markdown" onChange={(event) => set('file', event.target.files?.[0] || null)}/></label>
            {values.file && <p className="st-dialog__hint">The uploaded file is the meeting source. Participants, discussion points and the text above are not sent with a file upload.</p>}
            <p className="st-dialog__hint">Participants and discussion points are included in the source text saved to the Knowledge Sources API. Meeting mode and content input type remain separate fields. Live transcript is reserved for the Live Meeting Agent.</p>
          </>}
          {mode === 'meetingVersion' && <>
            <div className="st-dialog__hint">Current version: {values.expectedVersion}. Saving creates version {Number(values.expectedVersion) + 1}; the previous source version remains in its history.</div>
            <label>Meeting title<input required maxLength={200} value={values.title} onChange={(event) => set('title', event.target.value)}/></label>
            <div className="st-dialog__row"><label>Meeting type<select value={values.meetingMode} onChange={(event) => set('meetingMode', event.target.value)}><option value="Online">Online</option><option value="InPerson">In person</option></select></label><label>Content input type<select value={values.meetingSourceType} onChange={(event) => set('meetingSourceType', event.target.value)}><option value="ManualNotes">Manual notes</option><option value="Transcript">Transcript</option></select></label></div>
            <label>Meeting date and time<input type="datetime-local" required value={values.meetingAt} onChange={(event) => set('meetingAt', event.target.value)}/></label>
            <label>Updated source notes<textarea required rows="9" maxLength={256000} value={values.text} onChange={(event) => set('text', event.target.value)} placeholder="Update the original meeting notes or transcript…"/></label>
            <p className="st-dialog__hint">This creates a new version through the existing Knowledge Sources API. It does not erase the previous version.</p>
          </>}
          {error && <div className="st-dialog__error" role="alert">{error}</div>}
          <footer className="st-dialog__footer"><button type="button" className="st-dialog__cancel" onClick={onClose} disabled={busy}>Cancel</button><button type="submit" className="st-dialog__submit" disabled={busy || (mode === 'project' && !clients.length) || (mode === 'meeting' && !clients.length) || (mode === 'employee' && !roles.length)}>{busy ? 'Saving…' : mode === 'meetingVersion' ? 'Save new version' : mode === 'meeting' ? 'Save meeting note' : mode === 'clientEdit' ? 'Save client' : mode === 'client' ? 'Create client' : mode === 'projectEdit' ? 'Save project' : mode === 'employee' ? 'Create employee' : 'Create project'}</button></footer>
        </form>
      </section>
    </div>
  );
}
