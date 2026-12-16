import { useMemo, useState } from 'react';
import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
const Icon = WorkspaceIcon;
const PROJECT_STATUSES = ['Not Started', 'In Progress', 'On Hold', 'Completed', 'Cancelled', 'Archived'];
function read(value, camel, pascal) { return value?.[camel] ?? value?.[pascal]; }
function projectIdOf(project) { return String(read(project, 'projectId', 'ProjectId') ?? read(project, 'id', 'Id') ?? ''); }
function projectLabel(project) { return read(project, 'projectName', 'ProjectName') || read(project, 'name', 'Name') || projectIdOf(project); }
function clientIdOf(client) { return String(read(client, 'clientId', 'ClientId') ?? read(client, 'id', 'Id') ?? ''); }
function clientLabel(client) { return read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name') || clientIdOf(client); }
function projectStatus(value) {
  if (typeof value === 'number' || /^\d+$/.test(String(value ?? ''))) return PROJECT_STATUSES[Number(value)] || 'Unknown';
  const normalized = String(value ?? '').replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' ').replaceAll('-', ' ');
  return normalized || 'Unknown';
}
function formatDate(value) {
  if (!value) return '—';
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? '—' : date.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
}
function stateClass(value) {
  const state = value.toLowerCase();
  if (state === 'completed') return 'is-good';
  if (['cancelled', 'archived'].includes(state)) return 'is-muted';
  if (state === 'on hold') return 'is-failed';
  return 'is-processing';
}

export default function ProjectsPage({ projects = [], clients = [], sourceCounts = new Map(), loading = false, query = '', canCreateProject = false, canCreateClient = false, canUpdateProject = false, onCreate, onCreateClient, onOpenProject, onEditProject, onManageProject, onRefresh }) {
  const [statusFilter, setStatusFilter] = useState('');
  const [clientFilter, setClientFilter] = useState('');
  const [selectedProject, setSelectedProject] = useState(null);
  const clientById = useMemo(() => new Map(clients.map((client) => [clientIdOf(client), client])), [clients]);
  const term = query.trim().toLowerCase();
  const visibleProjects = projects.filter((project) => {
    const clientId = String(read(project, 'clientId', 'ClientId') || '');
    const client = clientById.get(clientId);
    const status = projectStatus(read(project, 'projectStatus', 'ProjectStatus') ?? read(project, 'status', 'Status'));
    const matchesQuery = !term || [projectLabel(project), projectIdOf(project), read(project, 'description', 'Description'), client && clientLabel(client), status]
      .some((value) => String(value || '').toLowerCase().includes(term));
    return matchesQuery && (!statusFilter || status.toLowerCase() === statusFilter.toLowerCase()) && (!clientFilter || clientId === clientFilter);
  });
  const counts = PROJECT_STATUSES.reduce((result, status) => {
    result[status] = projects.filter((project) => projectStatus(read(project, 'projectStatus', 'ProjectStatus') ?? read(project, 'status', 'Status')).toLowerCase() === status.toLowerCase()).length;
    return result;
  }, {});
  const resetFilters = () => { setStatusFilter(''); setClientFilter(''); };

  return <div className="st-page st-projects-page st-view-enter">
    <header className="st-page-heading"><div><div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Projects</strong></div><span className="st-eyebrow">PROJECT PORTFOLIO</span><h1>Projects</h1><p>Track project ownership, delivery status, Jira mapping and connected knowledge.</p></div><div className="st-page-heading__actions"><span className="st-page-count">{visibleProjects.length} of {projects.length} projects</span><button type="button" className="st-page-action" onClick={onRefresh} disabled={loading}><Icon name="refresh" size={15}/> Refresh</button>{canCreateClient && <button type="button" className="st-page-action" onClick={onCreateClient}><Icon name="plus" size={15}/> New client</button>}{canCreateProject && <button type="button" className="st-page-action st-page-action--primary" onClick={onCreate}><Icon name="plus" size={15}/> New project</button>}</div></header>
    <section className="st-project-metrics" aria-label="Project status summary">
      <div><span>ALL PROJECTS</span><strong>{projects.length}</strong><small>Accessible portfolio</small></div>
      <div><span>IN PROGRESS</span><strong>{counts['In Progress']}</strong><small>Active delivery</small></div>
      <div><span>COMPLETED</span><strong>{counts.Completed}</strong><small>Delivered projects</small></div>
      <div><span>ON HOLD</span><strong>{counts['On Hold']}</strong><small>Paused work</small></div>
    </section>
    <section className="st-data-table-card"><div className="st-data-table-heading"><div><h2>Project directory</h2><p>Select a project to inspect its full record, then open its knowledge graph or edit its details.</p></div><span className="st-table-live"><i/> API records</span></div>
      <div className="st-directory-toolbar"><label><span>Lifecycle status</span><select value={statusFilter} onChange={(event) => setStatusFilter(event.target.value)}><option value="">All statuses</option>{PROJECT_STATUSES.map((status) => <option key={status}>{status}</option>)}</select></label><label><span>Client</span><select value={clientFilter} onChange={(event) => setClientFilter(event.target.value)}><option value="">All clients</option>{clients.map((client) => <option key={clientIdOf(client)} value={clientIdOf(client)}>{clientLabel(client)}</option>)}</select></label><button type="button" className="st-directory-clear" onClick={resetFilters} disabled={!statusFilter && !clientFilter}>Clear filters</button></div>
      <div className="st-project-list"><div className="st-project-list__head st-project-list__head--managed"><span>PROJECT</span><span>CLIENT</span><span>STATUS</span><span>CREATED</span><span>JIRA MAPPING</span><span>ACTION</span></div>
      {visibleProjects.map((project, index) => {
        const id = projectIdOf(project);
        const clientId = String(read(project, 'clientId', 'ClientId') || '');
        const client = clientById.get(clientId);
        const jiraId = read(project, 'jiraProjectId', 'JiraProjectId');
        const companyId = read(project, 'companyId', 'CompanyId');
        const state = projectStatus(read(project, 'projectStatus', 'ProjectStatus') ?? read(project, 'status', 'Status'));
        const createdAt = read(project, 'createdAt', 'CreatedAt');
        const sourceCount = sourceCounts.get(id) || 0;
        return <div className="st-project-list__row st-project-list__row--managed" key={id}>
          <button type="button" className="st-project-list__main" title={`Project ID: ${id}${clientId ? `\nClient ID: ${clientId}` : ''}${companyId ? `\nCompany ID: ${companyId}` : ''}`} onClick={() => setSelectedProject(project)}>
            <i className={`st-project-list__mark st-project-list__mark--${index % 3}`}>{projectLabel(project).slice(0,1).toUpperCase()}</i><span><strong>{projectLabel(project)}</strong><small>{read(project, 'description', 'Description') || `${sourceCount} knowledge sources · ${id}`}</small></span>
          </button>
          <span className="st-project-list__client">{client ? clientLabel(client) : 'No client linked'}</span>
          <span><em className={`st-inline-status ${stateClass(state)}`}>{state}</em></span>
          <span className="st-project-list__date">{formatDate(createdAt)}</span>
          <span><em className={`st-inline-status ${jiraId ? 'is-good' : 'is-muted'}`}>{jiraId ? `Linked · ${jiraId}` : 'Not linked'}</em></span>
          <span className="st-project-list__actions"><button type="button" className="st-project-view" onClick={() => setSelectedProject(project)}>View</button>{onManageProject && <button type="button" className="st-project-view" onClick={() => onManageProject(project)}>Team</button>}{canUpdateProject && <button type="button" className="st-project-edit" onClick={() => onEditProject(project)}><Icon name="edit" size={14}/> Edit</button>}</span>
        </div>;
      })}
      {!loading && visibleProjects.length === 0 && <div className="st-page-empty">{projects.length ? 'No projects match these filters.' : 'No accessible projects were returned for this account.'}</div>}
      {loading && <div className="st-page-empty">Loading projects…</div>}</div>
    </section>
    {selectedProject && <div className="st-record-backdrop" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget) setSelectedProject(null); }}><section className="st-record-dialog" role="dialog" aria-modal="true" aria-labelledby="st-project-record-title">
      <header><div><span className="st-eyebrow">PROJECT OVERVIEW</span><h2 id="st-project-record-title">{projectLabel(selectedProject)}</h2><p>Project metadata supplied by the SynTrace workspace API.</p></div><button type="button" onClick={() => setSelectedProject(null)} aria-label="Close project details">×</button></header>
      <div className="st-record-details"><div><span>CLIENT</span><strong>{clientById.has(String(read(selectedProject, 'clientId', 'ClientId') || '')) ? clientLabel(clientById.get(String(read(selectedProject, 'clientId', 'ClientId') || ''))) : 'No client linked'}</strong></div><div><span>STATUS</span><strong>{projectStatus(read(selectedProject, 'projectStatus', 'ProjectStatus') ?? read(selectedProject, 'status', 'Status'))}</strong></div><div><span>CREATED</span><strong>{formatDate(read(selectedProject, 'createdAt', 'CreatedAt'))}</strong></div><div><span>KNOWLEDGE SOURCES</span><strong>{sourceCounts.get(projectIdOf(selectedProject)) || 0}</strong></div><div><span>JIRA PROJECT</span><strong>{read(selectedProject, 'jiraProjectId', 'JiraProjectId') || 'Not linked'}</strong></div><div><span>PROJECT ID</span><strong title={projectIdOf(selectedProject)}>{projectIdOf(selectedProject) || 'Not available'}</strong></div><div><span>CLIENT ID</span><strong title={read(selectedProject, 'clientId', 'ClientId')}>{read(selectedProject, 'clientId', 'ClientId') || 'Not available'}</strong></div><div><span>COMPANY ID</span><strong title={read(selectedProject, 'companyId', 'CompanyId')}>{read(selectedProject, 'companyId', 'CompanyId') || 'Not available'}</strong></div></div>
      <div className="st-record-projects"><div className="st-record-subheading"><h3>Project description</h3></div><p className="st-project-description">{read(selectedProject, 'description', 'Description') || 'No description has been provided.'}</p></div>
      <footer><button type="button" className="st-page-action" onClick={() => setSelectedProject(null)}>Close</button>{onManageProject && <button type="button" className="st-page-action" onClick={() => { const project = selectedProject; setSelectedProject(null); onManageProject(project); }}>Team &amp; Jira</button>}{onOpenProject && <button type="button" className="st-page-action" onClick={() => { const project = selectedProject; setSelectedProject(null); onOpenProject(project); }}><Icon name="graph" size={14}/> Open knowledge graph</button>}{canUpdateProject && <button type="button" className="st-page-action st-page-action--primary" onClick={() => { const project = selectedProject; setSelectedProject(null); onEditProject(project); }}><Icon name="edit" size={14}/> Edit project</button>}</footer>
    </section></div>}
  </div>;
}
