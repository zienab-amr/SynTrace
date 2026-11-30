import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
const Icon = WorkspaceIcon;
function read(value, camel, pascal) { return value?.[camel] ?? value?.[pascal]; }
function projectIdOf(project) { return String(read(project, 'projectId', 'ProjectId') ?? read(project, 'id', 'Id') ?? ''); }
function projectLabel(project) { return read(project, 'projectName', 'ProjectName') || read(project, 'name', 'Name') || projectIdOf(project); }
function clientIdOf(client) { return String(read(client, 'clientId', 'ClientId') ?? read(client, 'id', 'Id') ?? ''); }
function clientLabel(client) { return read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name') || clientIdOf(client); }

export default function ProjectsPage({ projects, clients, sourceCounts, loading, query, isAdmin, onCreate, onCreateClient, onOpenProject }) {
  const clientById = new Map(clients.map((client) => [clientIdOf(client), client]));
  const term = query.trim().toLowerCase();
  const visibleProjects = projects.filter((project) => {
    const client = clientById.get(String(read(project, 'clientId', 'ClientId') || ''));
    return !term || [projectLabel(project), projectIdOf(project), read(project, 'description', 'Description'), client && clientLabel(client)].some((value) => String(value || '').toLowerCase().includes(term));
  });
  return <div className="st-page st-projects-page st-view-enter">
    <header className="st-page-heading"><div><div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Projects</strong></div><span className="st-eyebrow">PROJECT PORTFOLIO</span><h1>Projects</h1><p>Every accessible project, with its client, Jira mapping and knowledge coverage.</p></div><div className="st-page-heading__actions"><span className="st-page-count">{visibleProjects.length} of {projects.length} projects</span>{isAdmin && <><button type="button" className="st-page-action" onClick={onCreateClient}><Icon name="plus" size={15}/> New client</button><button type="button" className="st-page-action st-page-action--primary" onClick={onCreate}><Icon name="plus" size={15}/> New project</button></>}</div></header>
    <section className="st-data-table-card"><div className="st-data-table-heading"><div><h2>Project records</h2><p>Choose a project to inspect its connected workspace context.</p></div><span className="st-table-live"><i/> API records</span></div>
      <div className="st-project-list"><div className="st-project-list__head"><span>PROJECT</span><span>CLIENT</span><span>JIRA MAPPING</span><span>KNOWLEDGE</span><span>OPEN</span></div>
      {visibleProjects.map((project, index) => { const id = projectIdOf(project); const client = clientById.get(String(read(project, 'clientId', 'ClientId') || '')); const jiraId = read(project, 'jiraProjectId', 'JiraProjectId'); const sourceCount = sourceCounts.get(id) || 0; return <button type="button" className="st-project-list__row" key={id} onClick={() => onOpenProject(project)}><span className="st-project-list__name"><i className={`st-project-list__mark st-project-list__mark--${index % 3}`}>{projectLabel(project).slice(0,1).toUpperCase()}</i><span><strong>{projectLabel(project)}</strong><small>{read(project, 'description', 'Description') || id}</small></span></span><span className="st-project-list__client">{client ? clientLabel(client) : 'No client linked'}</span><span><em className={`st-inline-status ${jiraId ? 'is-good' : 'is-muted'}`}>{jiraId ? `Linked · ${jiraId}` : 'Not linked'}</em></span><span className="st-project-list__sources">{sourceCount} sources</span><span className="st-project-list__open">View context <Icon name="arrow" size={14}/></span></button>; })}
      {!loading && visibleProjects.length === 0 && <div className="st-page-empty">{projects.length ? 'No projects match your search.' : 'No accessible projects were returned for this account.'}</div>}
      {loading && <div className="st-page-empty">Loading projects…</div>}</div>
    </section>
  </div>;
}
