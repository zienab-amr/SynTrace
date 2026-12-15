import { useEffect, useMemo } from 'react';
import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
import GraphRecordDetails from './Details/GraphRecordDetails.jsx';
import './knowledge-graph-page.css';
const Icon = WorkspaceIcon;

export default function KnowledgeGraphPage({ nodes, edges, graphHeight, totals, query, setQuery, searchRef, selectedId, setSelectedId, category, setCategory, zoom, setZoom, categories = ['All', 'Work', 'Knowledge', 'Clients'], sourceLabel = 'API-DERIVED RELATIONSHIPS', onRefresh, refreshing = false, onExpand, expandingId = '', expandError = '', banner = null }) {
  const visibleNodeIds = useMemo(() => {
    const term = query.trim().toLowerCase();
    return new Set(nodes.filter((node) => {
      const categoryMatch = category === 'All' || node.group === category;
      const queryMatch = !term || [node.title, node.type, node.subtitle, node.description].some((value) => String(value).toLowerCase().includes(term));
      return categoryMatch && queryMatch;
    }).map((node) => node.id));
  }, [nodes, query, category]);
  const selectedNode = visibleNodeIds.size ? (nodes.find((node) => node.id === selectedId && visibleNodeIds.has(node.id)) || nodes.find((node) => visibleNodeIds.has(node.id))) : null;
  const connectedNodes = selectedNode ? selectedNode.related.map((id) => nodes.find((node) => node.id === id)).filter(Boolean) : [];

  useEffect(() => {
    if (visibleNodeIds.size && !visibleNodeIds.has(selectedId)) setSelectedId([...visibleNodeIds][0]);
  }, [visibleNodeIds, selectedId, setSelectedId]);

  return (
    <section className="st-graph-view st-view-enter" aria-label="Knowledge Graph explorer">
      <div className="st-view-heading">
        <div><div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Knowledge Graph</strong></div><span className="st-eyebrow">CONNECTED WORKSPACE RECORDS</span><h1>Knowledge Graph</h1><p>Explore relationships that are explicitly returned by your company-scoped project and knowledge APIs.</p></div>
        <span className="st-demo-tag"><i/> {sourceLabel}</span>
      </div>
      <div className="st-graph-toolbar">
        <label className="st-graph-search"><Icon name="search" size={16}/><input ref={searchRef} value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search projects, clients and sources…" aria-label="Search graph"/><kbd>⌘ K</kbd></label>
        <div className="st-graph-categories" role="group" aria-label="Filter graph records">{categories.map((value) => <button type="button" key={value} className={category === value ? 'is-active' : ''} onClick={() => setCategory(value)}>{value}</button>)}</div>
        {onRefresh && <button type="button" className="st-graph-refresh" onClick={onRefresh} disabled={refreshing}>{refreshing ? 'Refreshing…' : 'Refresh'}</button>}
        <div className="st-graph-zoom"><button type="button" aria-label="Zoom out" onClick={() => setZoom((value) => Math.max(.85, +(value - .1).toFixed(1)))}>−</button><span>{Math.round(zoom * 100)}%</span><button type="button" aria-label="Zoom in" onClick={() => setZoom((value) => Math.min(1.15, +(value + .1).toFixed(1)))}>+</button><button type="button" onClick={() => setZoom(1)}>Reset</button></div>
      </div>
      {banner}
      <div className="st-graph-summary"><div><span className="st-graph-summary__line st-graph-summary__line--source"/><strong>Clients</strong><small>Company client records</small></div><div><span className="st-graph-summary__line st-graph-summary__line--derived"/><strong>Knowledge sources</strong><small>Published or accessible source records</small></div><div><span className="st-graph-summary__line st-graph-summary__line--work"/><strong>Projects</strong><small>Accessible project records</small></div><span className="st-graph-summary__count">{visibleNodeIds.size} of {nodes.length} records shown</span></div>
      <div className="st-graph-layout">
        <div className="st-graph-canvas-wrap">
          <div className="st-graph-canvas-scroll">
            <div className="st-graph-canvas-inner" style={{ '--graph-zoom': zoom, height: `${graphHeight / zoom}px` }}>
              {nodes.length > 0 && <>
                <svg className="st-graph-edges" viewBox={`0 0 1040 ${graphHeight}`}  preserveAspectRatio="none" role="img" aria-label="Relationships between the records you can access">
                  <defs><linearGradient id="st-edge-gradient" x1="0" x2="1"><stop offset="0%" stopColor="#31B9FF"/><stop offset="100%" stopColor="#20DDA8"/></linearGradient><marker id="st-edge-arrow" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="5" markerHeight="5" orient="auto-start-reverse"><path d="M 0 0 L 10 5 L 0 10 z" fill="context-stroke"/></marker></defs>
                  {edges.map((edge, index) => { const active = edge.from === selectedId || edge.to === selectedId; const visible = visibleNodeIds.has(edge.from) && visibleNodeIds.has(edge.to); return <g key={`${edge.from}-${edge.to}`} className={`st-graph-edge-group ${active ? 'is-active' : ''} ${visible ? '' : 'is-hidden'}`} style={{ '--edge-order': index }}><path className="st-graph-edge" d={edge.d} markerEnd="url(#st-edge-arrow)"/><text className="st-graph-edge-label" x={edge.lx} y={edge.ly}>{edge.label}</text></g>; })}
                </svg>
                {nodes.map((node, index) => { const visible = visibleNodeIds.has(node.id); const related = Boolean(selectedNode?.related.includes(node.id)); return <button type="button" key={node.id} className={`st-graph-node st-graph-node--${node.tone} ${selectedId === node.id ? 'is-selected' : ''} ${related ? 'is-related' : ''} ${visible ? '' : 'is-hidden'}`} style={{ left: `${(node.x / 1040) * 100}%`, top: `${(node.y / graphHeight) * 100}%`, '--node-order': index }} onClick={() => setSelectedId(node.id)} aria-pressed={selectedId === node.id}><span className="st-graph-node__type"><i/>{node.type}</span><strong>{node.title}</strong><small>{node.subtitle}</small></button>; })}
                {!visibleNodeIds.size && <div className="st-graph-empty"><strong>No matching workspace records</strong><span>Change the search term or select another record group.</span></div>}
                <span className="st-graph-axis st-graph-axis--left">CLIENT RECORDS</span><span className="st-graph-axis st-graph-axis--center">PROJECT CONTEXT</span><span className="st-graph-axis st-graph-axis--right">KNOWLEDGE SOURCES</span>
              </>}
              {!nodes.length && <div className="st-graph-empty st-graph-empty--static"><strong>No connected records are available yet</strong><span>Create or assign projects, clients and knowledge sources to reveal their actual relationships here.</span></div>}
            </div>
          </div>
          <div className="st-graph-canvas-footer"><span><i className="st-graph-legend-dot st-graph-legend-dot--source"/> Client</span><span><i className="st-graph-legend-dot st-graph-legend-dot--derived"/> Knowledge source</span><span><i className="st-graph-legend-dot st-graph-legend-dot--work"/> Project</span><small>Relationships are returned by the Knowledge Graph Gateway for your permissions.</small></div>
        </div>
        <GraphRecordDetails selectedNode={selectedNode} connectedNodes={connectedNodes} onSelect={setSelectedId} onExpand={onExpand} expanding={expandingId === selectedNode?.id} expandError={expandError}/>
      </div>
    </section>
  );
}
