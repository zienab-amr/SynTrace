import { useEffect, useState } from 'react';
import { getJiraProjectOptions, getProjectGitHubActivity, getProjectMembers, mapProjectJira, removeProjectMember, setProjectMember } from '../../services/workspaceService.js';
import './workspace-dialog.css';

const MEMBER_ROLES = ['Member', 'ProductOwner', 'ProjectManager'];
const pick = (record, ...keys) => keys.map((key) => record?.[key]).find((item) => item !== undefined && item !== null);
const messageOf = (error, fallback) => error?.data?.detail || error?.data?.message || error?.data?.title || error?.message || fallback;
const shortDate = (value) => { const date = value ? new Date(value) : null; return date && !Number.isNaN(date.getTime()) ? date.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' }) : ''; };
const safeUrl = (value) => (/^https:\/\//i.test(String(value || '')) ? value : '');
const nameOf = (person) => `${pick(person, 'firstName', 'FirstName') ?? ''} ${pick(person, 'lastName', 'LastName') ?? ''}`.trim() || pick(person, 'email', 'Email') || 'Employee';

// Project team (GET/PUT/DELETE /api/projects/{id}/members) and Jira mapping (PUT /api/projects/{id}/jira).
export default function ProjectManageDialog({ project, employees = [], canManageMembers = false, canMapJira = false, canReadGitHub = false, canReadJira = false, onClose, onChanged }) {
  const projectId = String(pick(project, 'projectId', 'ProjectId', 'id', 'Id') ?? '');
  const projectName = pick(project, 'projectName', 'ProjectName', 'name', 'Name') || projectId;
  const [members, setMembers] = useState({ loading: true, error: '', items: [] });
  const [jira, setJira] = useState({ loading: canMapJira, error: '', options: [], selected: String(pick(project, 'jiraProjectId', 'JiraProjectId') ?? '') });
  const [activity, setActivity] = useState({ kind: 'pull_request', loading: true, loadingMore: false, error: '', source: null, items: [], nextOffset: null });
  const [addEmployee, setAddEmployee] = useState('');
  const [addRole, setAddRole] = useState('Member');
  const [busy, setBusy] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');

  const loadMembers = async () => {
    try { setMembers({ loading: false, error: '', items: await getProjectMembers(projectId) }); }
    catch (cause) { setMembers({ loading: false, error: messageOf(cause, 'Members could not be loaded.'), items: [] }); }
  };

  useEffect(() => { loadMembers(); /* eslint-disable-next-line react-hooks/exhaustive-deps */ }, [projectId]);
  useEffect(() => {
    if (!canReadGitHub) { setActivity((current) => ({ ...current, loading: false, items: [], nextOffset: null })); return undefined; }
    let active = true;
    setActivity((current) => ({ ...current, loading: true, error: '', items: [], nextOffset: null }));
    getProjectGitHubActivity(projectId, activity.kind, 0)
      .then((page) => { if (active) setActivity((current) => ({ ...current, loading: false, source: page.source, items: page.items, nextOffset: page.nextOffset })); })
      .catch((cause) => { if (active) setActivity((current) => ({ ...current, loading: false, items: [], error: cause?.status === 404 ? 'No synchronized GitHub repository is linked to this project yet.' : messageOf(cause, 'GitHub activity could not be loaded.') })); });
    return () => { active = false; };
  }, [projectId, activity.kind, canReadGitHub]);
  const loadMoreActivity = async () => {
    if (activity.nextOffset === null || activity.loadingMore) return;
    setActivity((current) => ({ ...current, loadingMore: true }));
    try {
      const page = await getProjectGitHubActivity(projectId, activity.kind, activity.nextOffset);
      setActivity((current) => ({ ...current, loadingMore: false, items: [...current.items, ...page.items], nextOffset: page.nextOffset }));
    } catch (cause) { setActivity((current) => ({ ...current, loadingMore: false, error: messageOf(cause, 'More activity could not be loaded.') })); }
  };
  useEffect(() => {
    if (!canMapJira) return;
    let active = true;
    getJiraProjectOptions()
      .then((options) => { if (active) setJira((current) => ({ ...current, loading: false, options })); })
      .catch((cause) => { if (active) setJira((current) => ({ ...current, loading: false, error: cause?.status === 409 ? 'Connect the company to Jira first to map this project.' : messageOf(cause, 'Jira projects could not be loaded.') })); });
    return () => { active = false; };
  }, [canMapJira]);
  useEffect(() => {
    const onKeyDown = (event) => { if (event.key === 'Escape' && !busy) onClose(); };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [busy, onClose]);

  const run = async (name, action, success) => {
    setBusy(name); setError(''); setNotice('');
    try { await action(); setNotice(success); await onChanged?.(success); return true; }
    catch (cause) { setError(messageOf(cause, 'The request could not be completed.')); return false; }
    finally { setBusy(''); }
  };

  const memberIds = new Set(members.items.map((item) => String(pick(item, 'employeeId', 'EmployeeId'))));
  const candidates = employees.filter((employee) => !memberIds.has(String(pick(employee, 'id', 'Id'))));

  const add = async () => {
    if (!addEmployee) return;
    if (await run('add', () => setProjectMember(projectId, addEmployee, addRole), 'Member saved.')) { setAddEmployee(''); await loadMembers(); }
  };
  const changeRole = async (employeeId, role) => { await run(`role-${employeeId}`, () => setProjectMember(projectId, employeeId, role), 'Member role updated.'); await loadMembers(); };
  const remove = async (employeeId) => { await run(`remove-${employeeId}`, () => removeProjectMember(projectId, employeeId), 'Member removed.'); await loadMembers(); };
  const saveJira = () => run('jira', () => mapProjectJira(projectId, jira.selected), jira.selected ? 'Jira project mapped.' : 'Jira mapping removed.');

  return (
    <div className="st-dialog-backdrop" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget && !busy) onClose(); }}>
      <section className="st-dialog" role="dialog" aria-modal="true" aria-labelledby="st-project-manage-title">
        <header className="st-dialog__header">
          <div><span className="st-section-label">PROJECT TEAM</span><h2 id="st-project-manage-title">{projectName}</h2><p>Members, GitHub activity and Jira mapping.</p></div>
          <button type="button" className="st-dialog__close" onClick={onClose} disabled={Boolean(busy)} aria-label="Close dialog">×</button>
        </header>
        <div className="st-dialog__form">
          <div className="st-dialog__section-heading"><div><strong>Members</strong><span>Product Owners and Project Managers can review meeting evidence for this project.</span></div></div>
          {members.loading ? <p className="st-dialog__hint">Loading members…</p> : members.error ? <div className="st-dialog__error" role="alert">{members.error}</div> : !members.items.length ? <p className="st-dialog__hint">No members are assigned to this project yet.</p> : (
            <div className="st-dialog__point-list">
              {members.items.map((member) => {
                const id = String(pick(member, 'employeeId', 'EmployeeId')); const role = pick(member, 'role', 'Role') ?? 'Member';
                return <div key={id} style={{ display: 'flex', gap: 8, alignItems: 'center', justifyContent: 'space-between' }}>
                  <span><strong>{nameOf(member)}</strong><br/><small>{pick(member, 'email', 'Email') || id}</small></span>
                  {canManageMembers ? <span style={{ display: 'flex', gap: 8 }}>
                    <select value={role} onChange={(event) => changeRole(id, event.target.value)} disabled={Boolean(busy)} aria-label={`Role for ${nameOf(member)}`}>{MEMBER_ROLES.map((value) => <option key={value} value={value}>{value.replace(/([a-z])([A-Z])/g, '$1 $2')}</option>)}</select>
                    <button type="button" className="st-dialog__cancel" onClick={() => remove(id)} disabled={Boolean(busy)}>Remove</button>
                  </span> : <em>{String(role).replace(/([a-z])([A-Z])/g, '$1 $2')}</em>}
                </div>;
              })}
            </div>
          )}
          {canManageMembers && <div className="st-dialog__row">
            <label>Add member<select value={addEmployee} onChange={(event) => setAddEmployee(event.target.value)} disabled={Boolean(busy)}><option value="">Choose an employee</option>{candidates.map((employee) => { const id = String(pick(employee, 'id', 'Id')); return <option key={id} value={id}>{nameOf(employee)}</option>; })}</select></label>
            <label>Project role<select value={addRole} onChange={(event) => setAddRole(event.target.value)} disabled={Boolean(busy)}>{MEMBER_ROLES.map((value) => <option key={value} value={value}>{value.replace(/([a-z])([A-Z])/g, '$1 $2')}</option>)}</select></label>
          </div>}
          {canManageMembers && <footer className="st-dialog__footer"><button type="button" className="st-dialog__submit" onClick={add} disabled={Boolean(busy) || !addEmployee}>{busy === 'add' ? 'Adding…' : 'Add to project'}</button></footer>}

          {canReadGitHub && <>
          <div className="st-dialog__section-heading"><div><strong>GitHub activity</strong><span>{activity.source?.fullName ? `${activity.source.fullName} · synchronized ${activity.source.lastSuccessAtUtc ? shortDate(activity.source.lastSuccessAtUtc) : 'not yet'}` : 'Commits and pull requests from the linked repository.'}</span></div></div>
          <div className="st-dialog__row" role="tablist" aria-label="Activity type">
            {[['pull_request', 'Pull requests'], ['commit', 'Commits']].map(([value, label]) => <button key={value} type="button" role="tab" aria-selected={activity.kind === value} className={activity.kind === value ? 'st-dialog__submit' : 'st-dialog__cancel'} onClick={() => setActivity((current) => ({ ...current, kind: value }))}>{label}</button>)}
          </div>
          {activity.loading ? <p className="st-dialog__hint">Loading GitHub activity…</p> : activity.error && !activity.items.length ? <p className="st-dialog__hint">{activity.error}</p> : !activity.items.length ? <p className="st-dialog__hint">No {activity.kind === 'commit' ? 'commits' : 'pull requests'} have been synchronized yet.</p> : (
            <div className="st-dialog__point-list">
              {activity.items.map((item, index) => {
                const a = item.activity || {};
                const isCommit = activity.kind === 'commit';
                const title = (isCommit ? a.message : a.title) || 'Untitled';
                const href = safeUrl(a.url);
                const when = shortDate(isCommit ? (a.commitDate || a.authoredAt) : (a.mergedAt || a.updatedAt || a.createdAt));
                const state = isCommit ? '' : (a.mergedAt ? 'merged' : a.draft ? 'draft' : a.state || '');
                return <div key={`${a.sha || a.number}-${index}`} style={{ display: 'grid', gap: 4 }}>
                  <span><strong>{String(title).split('\n')[0].slice(0, 140)}</strong></span>
                  <small>{isCommit ? String(a.sha || '').slice(0, 7) : `#${a.number}`}{a.authorLogin ? ` · ${a.authorLogin}` : ''}{state ? ` · ${state}` : ''}{when ? ` · ${when}` : ''}{!isCommit && a.headRef ? ` · ${a.headRef} → ${a.baseRef || ''}` : ''}{href ? <> · <a href={href} target="_blank" rel="noopener noreferrer">Open on GitHub</a></> : null}</small>
                  {canReadJira && (item.jira || []).length > 0 && <small>Jira: {(item.jira || []).map((issue) => `${issue.key}${issue.status ? ` (${issue.status})` : ''}`).join(', ')}</small>}
                  {canReadJira && (item.unresolvedJiraKeys || []).length > 0 && <small>Unmatched Jira keys: {(item.unresolvedJiraKeys || []).join(', ')}</small>}
                </div>;
              })}
            </div>
          )}
          {activity.nextOffset !== null && !activity.loading && <footer className="st-dialog__footer"><button type="button" className="st-dialog__cancel" onClick={loadMoreActivity} disabled={activity.loadingMore}>{activity.loadingMore ? 'Loading…' : 'Load more'}</button></footer>}
          </>}

          {canMapJira && <>
            <div className="st-dialog__section-heading"><div><strong>Jira mapping</strong><span>Link this project to a synced Jira project, or clear the link.</span></div></div>
            {jira.loading ? <p className="st-dialog__hint">Loading Jira projects…</p> : jira.error ? <div className="st-dialog__hint">{jira.error}</div> : <>
              <label>Jira project<select value={jira.selected} onChange={(event) => setJira({ ...jira, selected: event.target.value })} disabled={Boolean(busy)}><option value="">Not linked</option>{jira.options.map((option) => { const id = String(pick(option, 'jiraProjectId', 'JiraProjectId')); return <option key={id} value={id}>{pick(option, 'key', 'Key')} · {pick(option, 'name', 'Name')}</option>; })}</select></label>
              <footer className="st-dialog__footer"><button type="button" className="st-dialog__submit" onClick={saveJira} disabled={Boolean(busy)}>{busy === 'jira' ? 'Saving…' : 'Save Jira mapping'}</button></footer>
            </>}
          </>}

          {error && <div className="st-dialog__error" role="alert">{error}</div>}
          {notice && <p className="st-dialog__hint" role="status">{notice}</p>}
        </div>
      </section>
    </div>
  );
}
