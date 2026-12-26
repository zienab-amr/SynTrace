import { useMemo, useState } from 'react';
import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
import './clients-page.css';

const Icon = WorkspaceIcon;
const read = (value, camel, pascal) => value?.[camel] ?? value?.[pascal];
const clientIdOf = (client) => String(read(client, 'clientId', 'ClientId') ?? read(client, 'id', 'Id') ?? '');
const clientNameOf = (client) => read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name') || 'Unnamed client';
const CLIENT_STATUSES = ['Active', 'Archived', 'Blocked'];

function clientStatus(value) {
  if (typeof value === 'number' || /^\d+$/.test(String(value ?? ''))) return CLIENT_STATUSES[Number(value)] || 'Unknown';
  const normalized = String(value ?? '').replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' ');
  return normalized || 'Unknown';
}

export default function ClientsPage({ clients = [], projects = [], loading = false, error = '', query = '', canCreate = false, canUpdate = false, onCreate, onEdit, onRefresh }) {
  const [statusFilter, setStatusFilter] = useState('');
  const [selectedClient, setSelectedClient] = useState(null);
  const projectsPerClient = useMemo(() => {
    const map = new Map();
    projects.forEach((project) => {
      const id = String(read(project, 'clientId', 'ClientId') || '');
      if (id) map.set(id, [...(map.get(id) || []), project]);
    });
    return map;
  }, [projects]);
  const term = query.trim().toLowerCase();
  const visibleClients = clients.filter((client) => {
    const status = clientStatus(read(client, 'status', 'Status'));
    const matchesStatus = !statusFilter || status.toLowerCase() === statusFilter.toLowerCase();
    const matchesQuery = [clientNameOf(client), read(client, 'email', 'Email'), read(client, 'phoneNumber', 'PhoneNumber'), clientIdOf(client), status]
      .some((value) => String(value || '').toLowerCase().includes(term));
    return matchesStatus && matchesQuery;
  });
  const counts = CLIENT_STATUSES.reduce((result, status) => {
    result[status] = clients.filter((client) => clientStatus(read(client, 'status', 'Status')).toLowerCase() === status.toLowerCase()).length;
    return result;
  }, {});

  return <div className="st-page st-clients-page st-view-enter">
    <header className="st-page-heading">
      <div>
        <div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Clients</strong></div>
        <span className="st-eyebrow">CUSTOMER DIRECTORY</span>
        <h1>Clients</h1>
        <p>Client relationships, contact details and connected project portfolio.</p>
      </div>
      <div className="st-page-heading__actions">
        <span className="st-page-count">{visibleClients.length} of {clients.length} clients</span>
        <button type="button" className="st-page-action" onClick={onRefresh} disabled={loading}><Icon name="refresh" size={15}/> Refresh</button>
        {canCreate && <button type="button" className="st-page-action st-page-action--primary" onClick={onCreate}><Icon name="plus" size={15}/> New client</button>}
      </div>
    </header>

    <section className="st-client-metrics" aria-label="Client status summary">
      <div><span>ALL CLIENTS</span><strong>{clients.length}</strong><small>Company directory</small></div>
      <div><span>ACTIVE</span><strong>{counts.Active}</strong><small>Current relationships</small></div>
      <div><span>ARCHIVED</span><strong>{counts.Archived}</strong><small>Inactive records</small></div>
      <div><span>BLOCKED</span><strong>{counts.Blocked}</strong><small>Restricted relationships</small></div>
    </section>

    <section className="st-data-table-card">
      <div className="st-data-table-heading">
        <div><h2>Client records</h2><p>Open a client to review its contact profile and associated projects.</p></div>
        <span className="st-table-live"><i/> API records</span>
      </div>
      <div className="st-directory-toolbar">
        <label><span>Status</span><select value={statusFilter} onChange={(event) => setStatusFilter(event.target.value)}><option value="">All statuses</option>{CLIENT_STATUSES.map((status) => <option key={status}>{status}</option>)}</select></label>
        <button type="button" className="st-directory-clear" onClick={() => setStatusFilter('')} disabled={!statusFilter}>Clear status filter</button>
      </div>
      {error && <div className="st-page-warning">Client directory could not be loaded: {error}</div>}
      <div className="st-client-list">
        <div className="st-client-list__head"><span>CLIENT</span><span>EMAIL</span><span>PHONE</span><span>STATUS</span><span>PROJECTS</span><span>ACTION</span></div>
        {visibleClients.map((client) => {
          const id = clientIdOf(client);
          const status = clientStatus(read(client, 'status', 'Status'));
          const linkedProjects = projectsPerClient.get(id) || [];
          const statusClass = status.toLowerCase() === 'active' ? 'is-good' : status.toLowerCase() === 'blocked' ? 'is-failed' : 'is-muted';
          return <div className="st-client-list__row" key={id}>
            <button type="button" className="st-client-list__identity" onClick={() => setSelectedClient(client)}>
              <i>{clientNameOf(client).slice(0, 1).toUpperCase()}</i>
              <span><strong>{clientNameOf(client)}</strong><small>{id || 'Client record'}</small></span>
            </button>
            <span>{read(client, 'email', 'Email') || '—'}</span>
            <span>{read(client, 'phoneNumber', 'PhoneNumber') || '—'}</span>
            <span><em className={`st-inline-status ${statusClass}`}>{status}</em></span>
            <span>{linkedProjects.length} projects</span>
            <span className="st-client-row-actions">
              <button type="button" className="st-client-view" onClick={() => setSelectedClient(client)}>View</button>
              {canUpdate && <button type="button" className="st-client-edit" onClick={() => onEdit(client)}><Icon name="edit" size={14}/> Edit</button>}
            </span>
          </div>;
        })}
        {!loading && !visibleClients.length && <div className="st-page-empty">{clients.length ? 'No clients match these filters.' : 'No client records were returned for this company.'}</div>}
        {loading && <div className="st-page-empty">Loading clients…</div>}
      </div>
    </section>

    {selectedClient && <div className="st-record-backdrop" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget) setSelectedClient(null); }}>
      <section className="st-record-dialog" role="dialog" aria-modal="true" aria-labelledby="st-client-record-title">
        <header><div><span className="st-eyebrow">CLIENT PROFILE</span><h2 id="st-client-record-title">{clientNameOf(selectedClient)}</h2><p>Company client record and project relationships.</p></div><button type="button" onClick={() => setSelectedClient(null)} aria-label="Close client details">×</button></header>
        <div className="st-record-details">
          <div><span>STATUS</span><strong>{clientStatus(read(selectedClient, 'status', 'Status'))}</strong></div>
          <div><span>EMAIL</span><strong>{read(selectedClient, 'email', 'Email') || 'Not provided'}</strong></div>
          <div><span>PHONE</span><strong>{read(selectedClient, 'phoneNumber', 'PhoneNumber') || 'Not provided'}</strong></div>
          <div><span>CLIENT ID</span><strong title={clientIdOf(selectedClient)}>{clientIdOf(selectedClient) || 'Not available'}</strong></div>
        </div>
        <div className="st-record-projects"><div className="st-record-subheading"><h3>Associated projects</h3><span>{(projectsPerClient.get(clientIdOf(selectedClient)) || []).length}</span></div>
          {(projectsPerClient.get(clientIdOf(selectedClient)) || []).length ? (projectsPerClient.get(clientIdOf(selectedClient)) || []).map((project) => <div className="st-record-project" key={read(project, 'projectId', 'ProjectId') || read(project, 'id', 'Id')}><span><strong>{read(project, 'projectName', 'ProjectName') || read(project, 'name', 'Name') || 'Project'}</strong><small>{read(project, 'description', 'Description') || 'No description provided'}</small></span><em>{String(read(project, 'projectStatus', 'ProjectStatus') ?? read(project, 'status', 'Status') ?? 'Unknown').replace(/([a-z])([A-Z])/g, '$1 $2')}</em></div>) : <p className="st-record-empty">No projects are linked to this client yet.</p>}
        </div>
        <footer><button type="button" className="st-page-action" onClick={() => setSelectedClient(null)}>Close</button>{canUpdate && <button type="button" className="st-page-action st-page-action--primary" onClick={() => { const client = selectedClient; setSelectedClient(null); onEdit(client); }}><Icon name="edit" size={14}/> Edit client</button>}</footer>
      </section>
    </div>}
  </div>;
}
