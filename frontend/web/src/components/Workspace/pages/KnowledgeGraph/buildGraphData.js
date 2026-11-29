function read(value, camel, pascal) { return value?.[camel] ?? value?.[pascal]; }
function projectIdOf(project) { return String(read(project, 'projectId', 'ProjectId') ?? read(project, 'id', 'Id') ?? ''); }
function clientIdOf(client) { return String(read(client, 'clientId', 'ClientId') ?? read(client, 'id', 'Id') ?? ''); }
function sourceIdOf(source) { return String(read(source, 'id', 'Id') ?? ''); }
function sourceKind(source) { return String(read(source, 'kind', 'Kind') ?? 'Knowledge source'); }
function sourceStatus(source) { return String(read(source, 'status', 'Status') ?? 'Unknown'); }
function projectLabel(project) { return read(project, 'projectName', 'ProjectName') || read(project, 'name', 'Name') || projectIdOf(project); }
function clientLabel(client) { return read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name') || clientIdOf(client); }
function toneForIndex(index) { return ['blue', 'mint', 'amber'][index % 3]; }
function statusText(value) { if (!value) return 'Unknown'; return String(value).replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' '); }

export default function buildGraphData(projects, clients, sources) {
  const nodes = [];
  const edges = [];
  const clientById = new Map(clients.map((client) => [clientIdOf(client), client]));
  const projectById = new Map(projects.map((project) => [projectIdOf(project), project]));
  const usedClientIds = new Set(projects.map((project) => String(read(project, 'clientId', 'ClientId') || '')).filter(Boolean));
  sources.forEach((source) => {
    const clientId = String(read(source, 'clientId', 'ClientId') || '');
    if (clientId) usedClientIds.add(clientId);
  });
  const relevantClients = clients.filter((client) => usedClientIds.has(clientIdOf(client)));
  const graphHeight = Math.max(560, 118 + Math.max(relevantClients.length, projects.length, sources.length, 1) * 112);
  const yFor = (index) => 86 + index * 112;
  const clientPositions = new Map();
  const projectPositions = new Map();

  relevantClients.forEach((client, index) => {
    const clientId = clientIdOf(client);
    const id = `client:${clientId}`;
    const point = { x: 165, y: yFor(index) };
    clientPositions.set(clientId, point);
    nodes.push({
      id, ...point, group: 'Clients', type: 'Client', title: clientLabel(client),
      subtitle: read(client, 'email', 'Email') || clientId,
      tone: toneForIndex(index),
      description: `Client record ${clientId} returned by the authenticated Client API.`,
      source: 'GET /api/Client', related: [],
    });
  });

  projects.forEach((project, index) => {
    const projectId = projectIdOf(project);
    const id = `project:${projectId}`;
    const point = { x: 520, y: yFor(index) };
    projectPositions.set(projectId, point);
    const clientId = String(read(project, 'clientId', 'ClientId') || '');
    nodes.push({
      id, ...point, group: 'Work', type: 'Project', title: projectLabel(project),
      subtitle: clientById.has(clientId) ? clientLabel(clientById.get(clientId)) : (clientId || 'Client not linked'),
      tone: 'blue',
      description: read(project, 'description', 'Description') || 'Project record returned by the authenticated Projects API.',
      source: `GET /api/projects · ${projectId}`, related: [],
    });
    if (clientId && clientPositions.has(clientId)) {
      const targetId = `client:${clientId}`;
      nodes.find((node) => node.id === id)?.related.push(targetId);
      nodes.find((node) => node.id === targetId)?.related.push(id);
      const a = point; const b = clientPositions.get(clientId);
      edges.push({
        from: id, to: targetId, label: 'belongs to client',
        d: `M ${b.x + 86} ${b.y} C ${b.x + 205} ${b.y}, ${a.x - 205} ${a.y}, ${a.x - 86} ${a.y}`,
        lx: (a.x + b.x) / 2, ly: (a.y + b.y) / 2 - 9,
      });
    }
  });

  sources.forEach((source, index) => {
    const sourceId = sourceIdOf(source);
    const id = `source:${sourceId}`;
    const projectId = String(read(source, 'projectId', 'ProjectId') || '');
    const clientId = String(read(source, 'clientId', 'ClientId') || '');
    const point = { x: 875, y: yFor(index) };
    const kind = sourceKind(source);
    const title = read(source, 'title', 'Title') || `${statusText(kind)} source`;
    const status = sourceStatus(source);
    const type = kind === 'MeetingNotes' ? 'Meeting note' : kind === 'Documentation' ? 'Documentation' : kind === 'Requirements' ? 'Requirements' : 'Knowledge source';
    const project = projectById.get(projectId);
    nodes.push({
      id, ...point, group: 'Knowledge', type, title,
      subtitle: `${statusText(status)} · v${read(source, 'version', 'Version') ?? '—'}`,
      tone: 'mint',
      description: `Knowledge source ${sourceId}. Its relationship is based on the projectId/clientId returned by the backend.`,
      source: `GET /api/knowledge/sources · ${sourceId}`, related: [],
    });

    // A project-bound source must link to that exact accessible project. Do not
    // silently turn an inaccessible/missing project relationship into a client edge.
    const parentId = projectId
      ? (projectPositions.has(projectId) ? `project:${projectId}` : null)
      : (clientId && clientPositions.has(clientId) ? `client:${clientId}` : null);
    if (parentId) {
      nodes.find((node) => node.id === id)?.related.push(parentId);
      nodes.find((node) => node.id === parentId)?.related.push(id);
      const parent = nodes.find((node) => node.id === parentId);
      const a = parent; const b = nodes.find((node) => node.id === id);
      edges.push({
        from: id, to: parentId, label: project ? 'source for project' : 'client-level source',
        d: `M ${a.x + 86} ${a.y} C ${a.x + 205} ${a.y}, ${b.x - 205} ${b.y}, ${b.x - 86} ${b.y}`,
        lx: (a.x + b.x) / 2, ly: (a.y + b.y) / 2 - 9,
      });
    }
  });

  return { nodes, edges, graphHeight, totals: { clients: relevantClients.length, projects: projects.length, sources: sources.length } };
}
