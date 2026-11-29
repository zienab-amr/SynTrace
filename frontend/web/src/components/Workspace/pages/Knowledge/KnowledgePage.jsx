import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
const Icon = WorkspaceIcon;
function read(value, camel, pascal) { return value?.[camel] ?? value?.[pascal]; }
function statusText(value) { return value ? String(value).replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' ') : 'Unknown'; }
function sourceIdOf(source) { return String(read(source, 'id', 'Id') ?? ''); }
function sourceKind(source) { return String(read(source, 'kind', 'Kind') ?? 'Knowledge source'); }
function sourceStatus(source) { return String(read(source, 'status', 'Status') ?? 'Unknown'); }
function projectIdOf(project) { return String(read(project, 'projectId', 'ProjectId') ?? read(project, 'id', 'Id') ?? ''); }
function projectLabel(project) { return read(project, 'projectName', 'ProjectName') || read(project, 'name', 'Name') || projectIdOf(project); }
function clientIdOf(client) { return String(read(client, 'clientId', 'ClientId') ?? read(client, 'id', 'Id') ?? ''); }
function clientLabel(client) { return read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name') || clientIdOf(client); }

export default function KnowledgePage({ sources, projects, clients, loading, query, knowledgeAvailable, onOpenSource, onOpenGraph, onStartMeeting }) {
  const projectById = new Map(projects.map((project) => [projectIdOf(project), project]));
  const clientById = new Map(clients.map((client) => [clientIdOf(client), client]));
  const term = query.trim().toLowerCase();
  const visibleSources = sources.filter((source) => {
    const project = projectById.get(String(read(source, 'projectId', 'ProjectId') || ''));
    const client = clientById.get(String(read(source, 'clientId', 'ClientId') || ''));
    return !term || [read(source, 'title', 'Title'), sourceKind(source), sourceStatus(source), project && projectLabel(project), client && clientLabel(client)].some((value) => String(value || '').toLowerCase().includes(term));
  });
  return <div className="st-page st-knowledge-page st-view-enter">
    <header className="st-page-heading"><div><div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Knowledge</strong></div><span className="st-eyebrow">COMPANY KNOWLEDGE BASE</span><h1>Knowledge sources</h1><p>Documents, requirements and meeting knowledge are listed here. Open any source to inspect its original content and AI evidence.</p></div><div className="st-page-heading__actions"><span className="st-page-count">{visibleSources.length} sources</span><button type="button" className="st-page-action" onClick={onOpenGraph}><Icon name="graph" size={15}/> Open Knowledge Graph</button><button type="button" className="st-page-action st-page-action--primary" disabled={!projects.length} onClick={onStartMeeting}><Icon name="plus" size={15}/> New meeting analysis</button></div></header>
    {!knowledgeAvailable && <div className="st-page-warning"><Icon name="info" size={16}/> Knowledge sources are unavailable from the current API response. Refresh the workspace to retry.</div>}
    <section className="st-data-table-card"><div className="st-data-table-heading"><div><h2>Knowledge records</h2><p>Source details remain separate from the dashboard for easier review.</p></div><span className="st-table-live"><i/> Authenticated API</span></div>
      <div className="st-knowledge-list"><div className="st-knowledge-list__head"><span>KNOWLEDGE SOURCE</span><span>TYPE</span><span>PROJECT / CLIENT</span><span>STATUS</span><span>DETAILS</span></div>
      {visibleSources.map((source, index) => { const project = projectById.get(String(read(source, 'projectId', 'ProjectId') || '')); const client = clientById.get(String(read(source, 'clientId', 'ClientId') || '')); const title = read(source, 'title', 'Title') || `${statusText(sourceKind(source))} source`; const status = sourceStatus(source); return <button type="button" className="st-knowledge-list__row" key={sourceIdOf(source) || index} onClick={() => onOpenSource(source)}><span className="st-knowledge-list__name"><i><Icon name={sourceKind(source).toLowerCase().includes('meeting') ? 'calendar' : 'book'} size={17}/></i><span><strong>{title}</strong><small>Version {read(source, 'version', 'Version') ?? '—'} · {sourceIdOf(source) || 'No source ID'}</small></span></span><span>{statusText(sourceKind(source))}</span><span>{project ? projectLabel(project) : client ? clientLabel(client) : 'Workspace-level source'}</span><span><em className={`st-inline-status ${String(status).toLowerCase().includes('published') || String(status).toLowerCase().includes('approved') ? 'is-good' : 'is-muted'}`}>{statusText(status)}</em></span><span className="st-knowledge-list__open">View details <Icon name="arrow" size={14}/></span></button>; })}
      {!loading && visibleSources.length === 0 && <div className="st-page-empty">{sources.length ? 'No knowledge sources match your search.' : 'No knowledge sources are available yet.'}</div>}
      {loading && <div className="st-page-empty">Loading knowledge sources…</div>}</div>
    </section>
  </div>;
}
