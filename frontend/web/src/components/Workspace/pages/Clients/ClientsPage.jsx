import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
import './clients-page.css';

const Icon = WorkspaceIcon;
const read = (value, camel, pascal) => value?.[camel] ?? value?.[pascal];
const clientIdOf = (client) => String(read(client, 'clientId', 'ClientId') ?? read(client, 'id', 'Id') ?? '');
const clientNameOf = (client) => read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name') || 'Unnamed client';

function clientStatus(value) {
  if (typeof value === 'number') return ['Active', 'Archived', 'Blocked'][value] || 'Unknown';
  const normalized = String(value ?? '').replace(/([a-z])([A-Z])/g, '$1 $2');
  return normalized || 'Unknown';
}

export default function ClientsPage({ clients = [], projects = [], loading = false, error = '', query = '', isAdmin = false, onCreate, onEdit }) {
  const projectsPerClient = new Map();
  projects.forEach((project) => {
    const id = String(read(project, 'clientId', 'ClientId') || '');
    if (id) projectsPerClient.set(id, (projectsPerClient.get(id) || 0) + 1);
  });
  const term = query.trim().toLowerCase();
  const visibleClients = clients.filter((client) => [
    clientNameOf(client), read(client, 'email', 'Email'), read(client, 'phoneNumber', 'PhoneNumber'), clientIdOf(client), clientStatus(read(client, 'status', 'Status')),
  ].some((value) => String(value || '').toLowerCase().includes(term)));

  return <div className="st-page st-clients-page st-view-enter">
    <header className="st-page-heading">
      <div>
        <div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Clients</strong></div>
        <span className="st-eyebrow">CUSTOMER DIRECTORY</span>
        <h1>Clients</h1>
        <p>Manage client contacts and lifecycle status across your company projects.</p>
      </div>
      <div className="st-page-heading__actions">
        <span className="st-page-count">{visibleClients.length} of {clients.length} clients</span>
        {isAdmin && <button type="button" className="st-page-action st-page-action--primary" onClick={onCreate}><Icon name="plus" size={15}/> New client</button>}
      </div>
    </header>

    <section className="st-data-table-card">
      <div className="st-data-table-heading">
        <div><h2>Client records</h2><p>Names, contact details, status and linked project counts from the Client API.</p></div>
        <span className="st-table-live"><i/> API records</span>
      </div>
      {error && <div className="st-page-warning">Client directory could not be loaded: {error}</div>}
      <div className="st-client-list">
        <div className="st-client-list__head"><span>CLIENT</span><span>EMAIL</span><span>PHONE</span><span>STATUS</span><span>PROJECTS</span><span>ACTION</span></div>
        {visibleClients.map((client) => {
          const id = clientIdOf(client);
          const status = clientStatus(read(client, 'status', 'Status'));
          const statusClass = status.toLowerCase() === 'active' ? 'is-good' : status.toLowerCase() === 'blocked' ? 'is-failed' : 'is-muted';
          return <div className="st-client-list__row" key={id}>
            <span className="st-client-list__name"><i>{clientNameOf(client).slice(0, 1).toUpperCase()}</i><span><strong>{clientNameOf(client)}</strong><small>{id}</small></span></span>
            <span>{read(client, 'email', 'Email') || '—'}</span>
            <span>{read(client, 'phoneNumber', 'PhoneNumber') || '—'}</span>
            <span><em className={`st-inline-status ${statusClass}`}>{status}</em></span>
            <span>{projectsPerClient.get(id) || 0} projects</span>
            <span>{isAdmin ? <button type="button" className="st-client-edit" onClick={() => onEdit(client)}><Icon name="edit" size={14}/> Edit</button> : '—'}</span>
          </div>;
        })}
        {!loading && !visibleClients.length && <div className="st-page-empty">{clients.length ? 'No clients match your search.' : 'No client records were returned for this company.'}</div>}
        {loading && <div className="st-page-empty">Loading clients…</div>}
      </div>
    </section>
  </div>;
}
