import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
const Icon = WorkspaceIcon;
function read(value, camel, pascal) { return value?.[camel] ?? value?.[pascal]; }
function projectIdOf(project) { return String(read(project, 'projectId', 'ProjectId') ?? read(project, 'id', 'Id') ?? ''); }
function projectLabel(project) { return read(project, 'projectName', 'ProjectName') || read(project, 'name', 'Name') || projectIdOf(project); }
function clientIdOf(client) { return String(read(client, 'clientId', 'ClientId') ?? read(client, 'id', 'Id') ?? ''); }
function clientLabel(client) { return read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name') || clientIdOf(client); }
function projectStatus(value) {
  const labels = ['Not Started', 'In Progress', 'On Hold', 'Completed', 'Cancelled', 'Archived'];
  if (typeof value === 'number') return labels[value] || 'Unknown';
  const normalized = String(value ?? '').replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' ');
  return normalized || 'Unknown';
}
function formatDate(value) {
  if (!value) return '—';
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? '—' : date.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
}

export default function ProjectsPage({ projects = [], clients = [], sourceCounts = new Map(), loading = false, query = '', isAdmin = false, onCreate, onCreateClient, onOpenProject, onEditProject }) {
  const clientById = new Map(clients.map((client) => [clientIdOf(client), client]));
  const term = query.trim().toLowerCase();
  const visibleProjects = projects.filter((project) => {
    const client = clientById.get(String(read(project, 'clientId', 'ClientId') || ''));
    return !term || [projectLabel(project), projectIdOf(project), read(project, 'description', 'Description'), client && clientLabel(client), projectStatus(read(project, 'projectStatus', 'ProjectStatus') ?? read(project, 'status', 'Status'))].some((value) => String(value || '').toLowerCase().includes(term));
  });
  return <div className="st-page st-projects-page st-view-enter">
    <header className="st-page-heading"><div><div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Projects</strong></div><span className="st-eyebrow">PROJECT PORTFOLIO</span><h1>Projects</h1><p>Every accessible project, with its client, lifecycle status, Jira mapping and knowledge coverage.</p></div><div className="st-page-heading__actions"><span className="st-page-count">{visibleProjects.length} of {projects.length} projects</span>{isAdmin && <><button type="button" className="st-page-action" onClick={onCreateClient}><Icon name="plus" size={15}/> New client</button><button type="button" className="st-page-action st-page-action--primary" onClick={onCreate}><Icon name="plus" size={15}/> New project</button></>}</div></header>
    <section className="st-data-table-card"><div className="st-data-table-heading"><div><h2>Project records</h2><p>Project metadata returned by the API. Open a record to inspect its connected knowledge context.</p></div><span className="st-table-live"><i/> API records</span></div>
      <div className="st-project-list"><div className="st-project-list__head st-project-list__head--managed"><span>PROJECT</span><span>CLIENT</span><span>STATUS</span><span>CREATED</span><span>JIRA MAPPING</span><span>ACTION</span></div>
      {visibleProjects.map((project, index) => {
        const id = projectIdOf(project);
        const client = clientById.get(String(read(project, 'clientId', 'ClientId') || ''));
        const jiraId = read(project, 'jiraProjectId', 'JiraProjectId');
        const companyId = read(project, 'companyId', 'CompanyId');
        const clientId = read(project, 'clientId', 'ClientId');
        const state = projectStatus(read(project, 'projectStatus', 'ProjectStatus') ?? read(project, 'status', 'Status'));
        const createdAt = read(project, 'createdAt', 'CreatedAt');
        const sourceCount = sourceCounts.get(id) || 0;
        const stateClass = ['completed'].includes(state.toLowerCase()) ? 'is-good' : ['cancelled', 'archived'].includes(state.toLowerCase()) ? 'is-muted' : 'is-processing';
        return <div className="st-project-list__row st-project-list__row--managed" key={id}>
          <button type="button" className="st-project-list__main" title={`Project ID: ${id}${clientId ? `\nClient ID: ${clientId}` : ''}${companyId ? `\nCompany ID: ${companyId}` : ''}`} onClick={() => onOpenProject(project)}>
            <i className={`st-project-list__mark st-project-list__mark--${index % 3}`}>{projectLabel(project).slice(0,1).toUpperCase()}</i>
            <span><strong>{projectLabel(project)}</strong><small>{read(project, 'description', 'Description') || `${sourceCount} knowledge sources · ${id}`}</small></span>
          </button>
          <span className="st-project-list__client">{client ? clientLabel(client) : 'No client linked'}</span>
          <span><em className={`st-inline-status ${stateClass}`}>{state}</em></span>
          <span className="st-project-list__date">{formatDate(createdAt)}</span>
          <span><em className={`st-inline-status ${jiraId ? 'is-good' : 'is-muted'}`}>{jiraId ? `Linked · ${jiraId}` : 'Not linked'}</em></span>
          <span className="st-project-list__actions">{isAdmin ? <button type="button" className="st-project-edit" onClick={() => onEditProject(project)}><Icon name="edit" size={14}/> Edit</button> : <span className="st-project-list__sources">{sourceCount} sources</span>}</span>
        </div>;
      })}
      {!loading && visibleProjects.length === 0 && <div className="st-page-empty">{projects.length ? 'No projects match your search.' : 'No accessible projects were returned for this account.'}</div>}
      {loading && <div className="st-page-empty">Loading projects…</div>}</div>
    </section>
  </div>;
}
