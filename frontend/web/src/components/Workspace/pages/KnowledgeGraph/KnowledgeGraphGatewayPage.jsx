import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import KnowledgeGraphPage from './KnowledgeGraphPage.jsx';
import { LoadingState, ErrorState, EmptyState, ForbiddenState } from '../../../common/StateViews.jsx';
import { sessionScope } from '../../../../lib/sessionScope.js';
import { classifyError, errorMessage, isSilentError } from '../../../../lib/errors.js';
import { fetchKnowledgeGraph, fetchNeighbors, layoutGraph, mergeGraphs } from './knowledgeGraphService.js';

const EMPTY_GRAPH = { nodes: [], edges: [], truncated: false, partial: false, warnings: [], nodeTypes: [] };

/**
 * Data layer for the Knowledge Graph page. Nodes and edges come from the real Knowledge Graph Gateway
 * (GET /api/knowledge-graph, /neighbors); the existing visualization is reused for rendering.
 */
export default function KnowledgeGraphGatewayPage({ searchRef, initialQuery = '' }) {
  const [graph, setGraph] = useState(EMPTY_GRAPH);
  const [status, setStatus] = useState('loading'); // loading | ready | error | forbidden
  const [error, setError] = useState(null);
  const [refreshing, setRefreshing] = useState(false);
  const [expandingId, setExpandingId] = useState('');
  const [expandError, setExpandError] = useState('');
  const [query, setQuery] = useState(initialQuery);
  const [serverQuery, setServerQuery] = useState(initialQuery.trim().length >= 3 ? initialQuery.trim() : '');
  const [category, setCategory] = useState('All');
  const [selectedId, setSelectedId] = useState('');
  const [zoom, setZoom] = useState(1);
  const seq = useRef(0);

  // Logout / account or organization switch / permission change: the graph (restricted data) is dropped immediately.
  useEffect(() => sessionScope.registerCache(() => { seq.current += 1; setGraph(EMPTY_GRAPH); setSelectedId(''); setStatus('loading'); setError(null); }), []);

  const load = useCallback(async ({ background = false } = {}) => {
    const id = ++seq.current;
    if (background) setRefreshing(true); else setStatus('loading');
    setExpandError('');
    try {
      const next = await fetchKnowledgeGraph({ query: serverQuery });
      if (id !== seq.current) return;
      setGraph(next); setStatus('ready'); setError(null);
    } catch (caught) {
      if (isSilentError(caught) || id !== seq.current) return;
      if (classifyError(caught) === 'forbidden') { setGraph(EMPTY_GRAPH); setStatus('forbidden'); return; }
      setError(caught);
      if (!background) setStatus('error');
    } finally { if (id === seq.current) setRefreshing(false); }
  }, [serverQuery]);

  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    const onPermissions = () => load();
    window.addEventListener('st:permissions-changed', onPermissions);
    return () => window.removeEventListener('st:permissions-changed', onPermissions);
  }, [load]);

  // Debounce server-side search (the page also filters locally for instant feedback).
  useEffect(() => {
    const timer = window.setTimeout(() => setServerQuery(query.trim().length >= 3 ? query.trim() : ''), 450);
    return () => window.clearTimeout(timer);
  }, [query]);

  const expand = useCallback(async (nodeId) => {
    if (!nodeId || expandingId) return;
    const id = seq.current;
    setExpandingId(nodeId); setExpandError('');
    try {
      const extra = await fetchNeighbors(nodeId);
      if (id !== seq.current) return;
      setGraph((current) => mergeGraphs(current, extra));
    } catch (caught) {
      if (isSilentError(caught)) return;
      setExpandError(classifyError(caught) === 'forbidden' ? 'You do not have access to this record’s neighbors.' : errorMessage(caught));
    } finally { setExpandingId(''); }
  }, [expandingId]);

  const view = useMemo(() => layoutGraph(graph), [graph]);
  const categories = useMemo(() => ['All', ...new Set(view.nodes.map((node) => node.group))], [view.nodes]);

  if (status === 'loading') return <div className="st-graph-view"><LoadingState label="Loading the Knowledge Graph…"/></div>;
  if (status === 'forbidden') return <div className="st-graph-view"><ForbiddenState title="Knowledge Graph restricted" message="Your account cannot read the Knowledge Graph." onRetry={() => load()}/></div>;
  if (status === 'error') return <div className="st-graph-view"><ErrorState error={error} onRetry={() => load()}/></div>;

  return (
    <KnowledgeGraphPage
      nodes={view.nodes} edges={view.edges} graphHeight={view.graphHeight} totals={view.totals}
      query={query} setQuery={setQuery} searchRef={searchRef} selectedId={selectedId} setSelectedId={setSelectedId}
      category={category} setCategory={setCategory} zoom={zoom} setZoom={setZoom}
      categories={categories} sourceLabel="KNOWLEDGE GRAPH GATEWAY"
      onRefresh={() => load({ background: true })} refreshing={refreshing}
      onExpand={expand} expandingId={expandingId} expandError={expandError}
      banner={<>
        {graph.partial && <div className="st-graph-banner" role="status">Partial graph: some sources did not respond, so some relationships may be missing.{graph.warnings.length ? ` ${graph.warnings.join(' ')}` : ''}</div>}
        {graph.truncated && <div className="st-graph-banner" role="status">Showing the first records only. Search or expand a node to explore further.</div>}
        {error && <div className="st-graph-banner st-graph-banner--error" role="alert">Refresh failed: {errorMessage(error)} Showing the last loaded graph.</div>}
        {!view.nodes.length && <EmptyState title="No graph records available" message="The gateway returned no nodes you are authorized to see."/>}
      </>}
    />
  );
}
