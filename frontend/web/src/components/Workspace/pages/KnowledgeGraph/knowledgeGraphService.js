import { request } from '../../../../services/apiClient.js';
import { bool, num, pick, safeHttpsUrl, str, unwrap } from '../../../../lib/unwrap.js';

// Knowledge Graph Gateway contract:
//   GET /api/knowledge-graph            ?q=&types=&projectId=&limit=      -> { nodes, edges, truncated?, partial?, warnings? }
//   GET /api/knowledge-graph/neighbors  ?nodeId=&depth=&limit=            -> same shape, centred on nodeId
// The gateway returns ONLY what the caller is authorized to see (permission-aware); the client never widens it.

const COLUMN_BY_TYPE = [
  [/client|organization|company|customer/i, 0],
  [/meeting|document|knowledge|source|decision|note|wiki|requirement.?doc/i, 2],
];
export const columnForType = (type) => (COLUMN_BY_TYPE.find(([pattern]) => pattern.test(type)) || [null, 1])[1];
const GROUP_BY_COLUMN = ['Clients', 'Work', 'Knowledge'];
const TONES = ['blue', 'mint', 'amber'];

function normalizeCitation(raw = {}) {
  return {
    label: str(pick(raw, 'label', 'Label', 'title', 'Title', 'key', 'Key')),
    url: safeHttpsUrl(pick(raw, 'url', 'Url', 'href', 'Href')), // authorized https links only
    path: str(pick(raw, 'path', 'Path')),
    startLine: num(pick(raw, 'startLine', 'StartLine', 'line', 'Line'), 0),
    endLine: num(pick(raw, 'endLine', 'EndLine'), 0),
  };
}

export function normalizeGraph(payload) {
  const data = unwrap(payload) || {};
  const nodes = (pick(data, 'nodes', 'Nodes') || []).map((raw) => {
    const type = str(pick(raw, 'type', 'Type', 'kind', 'Kind', 'label', 'Label'), 'Record');
    return {
      id: str(pick(raw, 'id', 'Id', 'nodeId', 'NodeId')),
      type,
      title: str(pick(raw, 'title', 'Title', 'name', 'Name', 'displayName', 'DisplayName'), type),
      subtitle: str(pick(raw, 'subtitle', 'Subtitle', 'status', 'Status', 'key', 'Key')),
      description: str(pick(raw, 'description', 'Description', 'summary', 'Summary')),
      projectId: str(pick(raw, 'projectId', 'ProjectId')),
      url: safeHttpsUrl(pick(raw, 'url', 'Url', 'sourceUrl', 'SourceUrl')),
      citations: (pick(raw, 'citations', 'Citations', 'sources', 'Sources') || []).map(normalizeCitation).filter((item) => item.label || item.url),
      restricted: bool(pick(raw, 'restricted', 'Restricted')),
      expandable: pick(raw, 'hasMore', 'HasMore', 'expandable', 'Expandable') === undefined ? true : bool(pick(raw, 'hasMore', 'HasMore', 'expandable', 'Expandable')),
    };
  }).filter((node) => node.id);
  const edges = (pick(data, 'edges', 'Edges', 'relationships', 'Relationships') || []).map((raw) => ({
    id: str(pick(raw, 'id', 'Id')),
    from: str(pick(raw, 'source', 'Source', 'from', 'From', 'sourceId', 'SourceId', 'startNodeId', 'StartNodeId')),
    to: str(pick(raw, 'target', 'Target', 'to', 'To', 'targetId', 'TargetId', 'endNodeId', 'EndNodeId')),
    label: str(pick(raw, 'type', 'Type', 'label', 'Label', 'relationship', 'Relationship'), 'related to').replace(/_/g, ' ').toLowerCase(),
  })).filter((edge) => edge.from && edge.to);
  return {
    nodes, edges,
    truncated: bool(pick(data, 'truncated', 'Truncated')),
    partial: bool(pick(data, 'partial', 'Partial')),
    warnings: (pick(data, 'warnings', 'Warnings') || []).filter((item) => typeof item === 'string').slice(0, 5),
    nodeTypes: (pick(data, 'nodeTypes', 'NodeTypes', 'types', 'Types') || []).filter((item) => typeof item === 'string'),
  };
}

export async function fetchKnowledgeGraph({ query = '', types = [], projectId = '', limit = 150, signal } = {}) {
  const params = new URLSearchParams({ limit: String(limit) });
  if (query.trim()) params.set('search', query.trim());
  if (types.length === 1) params.set('nodeType', types[0]);
  if (projectId) params.set('projectId', projectId);
  return normalizeGraph(await request(`/api/knowledge-graph?${params}`, { signal, timeoutMs: 30000 }));
}

export async function fetchNeighbors(nodeId, { depth = 1, limit = 50, signal } = {}) {
  const params = new URLSearchParams({ nodeId, depth: String(depth), limit: String(limit) });
  return normalizeGraph(await request(`/api/knowledge-graph/neighbors?${params}`, { signal, timeoutMs: 30000 }));
}

export const mergeGraphs = (base, extra) => {
  const nodes = new Map(base.nodes.map((node) => [node.id, node]));
  extra.nodes.forEach((node) => nodes.set(node.id, { ...nodes.get(node.id), ...node }));
  const edges = new Map(base.edges.map((edge) => [`${edge.from}>${edge.to}>${edge.label}`, edge]));
  extra.edges.forEach((edge) => edges.set(`${edge.from}>${edge.to}>${edge.label}`, edge));
  return { ...base, nodes: [...nodes.values()], edges: [...edges.values()], truncated: base.truncated || extra.truncated, partial: base.partial || extra.partial, warnings: [...new Set([...base.warnings, ...extra.warnings])].slice(0, 5) };
};

/** Gateway graph -> the view model the existing visualization renders (columns, positions, curved edge paths). */
export function layoutGraph(graph) {
  const columns = [[], [], []];
  graph.nodes.forEach((node) => columns[columnForType(node.type)].push(node));
  const ROW = 112;
  const X = [165, 520, 875];
  const positioned = new Map();
  columns.forEach((list, col) => list.sort((a, b) => a.title.localeCompare(b.title)).forEach((node, index) => positioned.set(node.id, { x: X[col], y: 86 + index * ROW, col })));
  const related = new Map(graph.nodes.map((node) => [node.id, []]));
  graph.edges.forEach((edge) => { related.get(edge.from)?.push(edge.to); related.get(edge.to)?.push(edge.from); });
  const nodes = graph.nodes.map((node, index) => {
    const at = positioned.get(node.id);
    return {
      id: node.id, x: at.x, y: at.y, group: GROUP_BY_COLUMN[at.col], type: node.type, title: node.title,
      subtitle: node.subtitle || node.type, tone: TONES[(index + at.col) % TONES.length],
      description: node.restricted ? 'Details are restricted for your account.' : (node.description || `${node.type} record from the Knowledge Graph.`),
      source: `Knowledge Graph · ${node.id}`, related: [...new Set(related.get(node.id) || [])],
      citations: node.citations, url: node.url, expandable: node.expandable, restricted: node.restricted,
    };
  });
  const byId = new Map(nodes.map((node) => [node.id, node]));
  const edges = graph.edges.filter((edge) => byId.has(edge.from) && byId.has(edge.to)).map((edge) => {
    const a = byId.get(edge.from); const b = byId.get(edge.to);
    const [left, right] = a.x <= b.x ? [a, b] : [b, a];
    const sameColumn = a.x === b.x;
    const d = sameColumn
      ? `M ${a.x + 86} ${a.y} C ${a.x + 190} ${a.y}, ${b.x + 190} ${b.y}, ${b.x + 86} ${b.y}`
      : `M ${left.x + 86} ${left.y} C ${left.x + 205} ${left.y}, ${right.x - 205} ${right.y}, ${right.x - 86} ${right.y}`;
    return { from: edge.from, to: edge.to, label: edge.label, d, lx: (a.x + b.x) / 2, ly: (a.y + b.y) / 2 - 9 };
  });
  const rows = Math.max(1, ...columns.map((list) => list.length));
  return { nodes, edges, graphHeight: Math.max(560, 118 + rows * ROW), totals: { clients: columns[0].length, projects: columns[1].length, sources: columns[2].length } };
}
