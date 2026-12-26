import { useEffect, useState } from 'react';
import { consumePendingDeepLink } from '../../lib/deepLink.js';
import useResource from '../traceability/useResource.js';
import { EmptyState, ErrorState, ForbiddenState, LoadingState } from '../../components/common/StateViews.jsx';
import * as api from './tasksService.js';
import '../traceability/traceability.css';

const STATUSES = ['', 'To Do', 'In Progress', 'In Review', 'Done'];
const PRIORITIES = ['', 'Highest', 'High', 'Medium', 'Low', 'Lowest'];

function Detail({ issueKey, initialItem, canReadDetail, onClose }) {
  const r = useResource(() => canReadDetail ? api.getTask(issueKey) : Promise.resolve(initialItem), [issueKey, initialItem, canReadDetail]);
  return (
    <aside className="st-tr-graph__details" aria-label="Task details">
      <button type="button" className="st-state__button" onClick={onClose}>Close</button>
      {r.status === 'loading' && <LoadingState/>}
      {r.status === 'forbidden' && <ForbiddenState message="You do not have access to this task."/>}
      {r.status === 'notFound' && <EmptyState title="Task not found" message="It was removed or is outside your access."/>}
      {r.status === 'error' && <ErrorState error={r.error} onRetry={r.reload}/>}
      {r.status === 'ready' && (r.data ? <><h4 dir="ltr">{r.data.url ? <a href={r.data.url} target="_blank" rel="noopener noreferrer">{r.data.key}</a> : r.data.key}</h4><p dir="auto"><strong>{r.data.title}</strong></p>
        <p>{r.data.type} · {r.data.status} · {r.data.priority || 'No priority'}</p><p>Assignee: {r.data.assignee || 'Unassigned'}</p>{r.data.description && <p dir="auto">{r.data.description}</p>}</> : <EmptyState title="Issue details unavailable" message="The selected issue is no longer in the current results, or it is outside your detailed Jira access."/>)}
    </aside>
  );
}

export default function TasksPage({ projects = [], canReadProject = false, canReadOwn = false, canReadJira = false }) {
  const deepLink = consumePendingDeepLink('tasks');
  const [source, setSource] = useState(deepLink?.params?.id && canReadProject ? 'project' : canReadOwn ? 'me' : 'all');
  const [filters, setFilters] = useState({ status: '', priority: '', assigneeAccountId: '', q: '', page: 1 });
  const [projectId, setProjectId] = useState(String(deepLink?.params?.projectId || ''));
  const [selected, setSelected] = useState(String(deepLink?.params?.id && canReadProject ? deepLink.params.id : ''));
  const [deepLinkNotice, setDeepLinkNotice] = useState(deepLink?.params?.id && !canReadProject ? 'This Jira item requires project task access. Showing only the tasks permitted by your current grants.' : '');
  const sources = [...(canReadOwn ? [['me', 'My tasks']] : []), ...(canReadProject ? [['all', 'All tasks'], ['bugs', 'Bugs'], ['project', 'Project issues'], ['projectBugs', 'Project bugs']] : [])];
  useEffect(() => { if (!canReadProject && source !== 'me') { setSource(canReadOwn ? 'me' : 'all'); setProjectId(''); setSelected(''); } }, [canReadProject, canReadOwn, source]);
  const needsProject = source === 'project' || source === 'projectBugs';
  const load = () => {
    if (needsProject) {
      if (!projectId) return Promise.resolve({ items: [], total: 0, pageSize: 25 });
      return (source === 'project' ? api.listProjectIssues : api.listProjectBugs)(projectId, filters);
    }
    return ({ me: api.listMyTasks, all: api.listTasks, bugs: api.listBugs })[source](filters);
  };
  const r = useResource(load, [source, projectId, filters.status, filters.priority, filters.assigneeAccountId, filters.q, filters.page]);
  const set = (patch) => setFilters((current) => ({ ...current, ...patch, page: patch.page ?? 1 }));
  const pages = r.data ? Math.max(1, Math.ceil(r.data.total / (r.data.pageSize || 25))) : 1;
  const selectedItem = r.data?.items?.find((item) => item.key === selected) || null;
  return (
    <div className="st-tr st-view-enter">
      <header className="st-tr-head"><div><span className="st-eyebrow">JIRA WORK</span><h1>Tasks & bugs</h1><p>Issues are filtered and paginated on the server, scoped to the projects you can access.</p></div>
        <div className="st-notif-tabs st-tr-tabs" role="tablist" aria-label="Task source">{sources.map(([k, label]) => <button key={k} type="button" role="tab" aria-selected={source === k} className={source === k ? 'is-active' : ''} onClick={() => { setSource(k); setSelected(''); set({ page: 1 }); }}>{label}</button>)}</div></header>
      {deepLinkNotice && <div className="st-wf-banner" role="status">{deepLinkNotice}</div>}
      <div className="st-wf-row">
        {needsProject && canReadProject && <label className="st-wf-field">Project<select value={projectId} onChange={(e) => { setProjectId(e.target.value); set({ page: 1 }); }}><option value="">Select…</option>{projects.map((p) => { const id = String(p.projectId ?? p.ProjectId ?? p.id ?? ''); return <option key={id} value={id}>{p.projectName ?? p.name ?? p.Name ?? id}</option>; })}</select></label>}
        <label className="st-wf-field">Search<input type="search" value={filters.q} onChange={(e) => set({ q: e.target.value })}/></label>
        <label className="st-wf-field">Status<select value={filters.status} onChange={(e) => set({ status: e.target.value })}>{STATUSES.map((v) => <option key={v} value={v}>{v || 'All'}</option>)}</select></label>
        <label className="st-wf-field">Priority<select value={filters.priority} onChange={(e) => set({ priority: e.target.value })}>{PRIORITIES.map((v) => <option key={v} value={v}>{v || 'All'}</option>)}</select></label>
        {source !== 'me' && <label className="st-wf-field">Assignee Jira account ID<input type="text" dir="ltr" value={filters.assigneeAccountId} onChange={(e) => set({ assigneeAccountId: e.target.value })} placeholder="Jira account ID"/></label>}
      </div>
      <div className={selected ? 'st-tr-graph' : ''}>
        <div>
          {needsProject && !projectId ? <EmptyState title="Choose a project" message="Select a project to load its Jira issues."/>
            : r.status === 'loading' ? <LoadingState label="Loading issues…"/> : r.status === 'forbidden' ? <ForbiddenState message="You do not have permission to view these issues." onRetry={r.reload}/>
            : r.status === 'error' ? <ErrorState error={r.error} onRetry={r.reload}/> : !r.data?.items.length ? <EmptyState title="No issues match" message="Adjust the filters or check that Jira is connected for this project."/> : (
            <>
              <ul className="st-tr-list st-tr-catalog">{r.data.items.map((i) => <li key={i.key}><button type="button" className="st-tr-row" onClick={() => setSelected(i.key)}><strong dir="ltr">{i.key}</strong><span dir="auto">{i.title}</span><small>{i.status}</small><small>{i.priority}</small><small dir="auto">{i.assignee || 'Unassigned'}</small></button></li>)}</ul>
              <nav className="st-tr-pager" aria-label="Pagination"><button type="button" className="st-state__button" disabled={filters.page <= 1} onClick={() => set({ page: filters.page - 1 })}>Previous</button><span>Page {filters.page} of {pages} · {r.data.total} total</span><button type="button" className="st-state__button" disabled={filters.page >= pages} onClick={() => set({ page: filters.page + 1 })}>Next</button></nav>
            </>)}
        </div>
        {selected && <Detail issueKey={selected} initialItem={selectedItem} canReadDetail={canReadJira} onClose={() => setSelected('')}/>}
      </div>
    </div>
  );
}
