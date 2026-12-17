import { useEffect, useMemo, useState, useId, useRef } from 'react';
import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
import GraphRecordDetails from './Details/GraphRecordDetails.jsx';
import { focusLayout } from './focusLayout.js';
import './knowledge-graph-page.css';
import './graph-reference.css';
const Icon = WorkspaceIcon;
const recordIcon = node => /client|person|user/i.test(node.type) ? 'users' : /project/i.test(node.type) ? 'folder' : /issue|bug|task/i.test(node.type) ? 'tasks' : 'book';
export default function KnowledgeGraphPage({ nodes, edges, query, setQuery, searchRef, selectedId, setSelectedId, category, setCategory, zoom, setZoom, categories = ['All','Work','Knowledge','Clients'], sourceLabel = 'API-DERIVED RELATIONSHIPS', onRefresh, refreshing = false, onExpand, expandingId = '', expandError = '', banner = null }) {
  const [page,setPage] = useState(0);
  const [tab,setTab] = useState('Overview');
  const marker = useId();
  const canvasRef = useRef(null);
  const [fit,setFit] = useState(1);
  useEffect(()=>{const el=canvasRef.current;if(!el)return;const measure=()=>setFit(Math.max(.72,Math.min(1,el.clientWidth/800)));measure();const observer=typeof ResizeObserver==='function'?new ResizeObserver(measure):null;observer?.observe(el);return()=>observer?.disconnect()},[]);
  const scale=fit*zoom;
  const visible = useMemo(() => nodes.filter(node => (category==='All'||node.group===category) && (!query.trim() || [node.title,node.type,node.subtitle,node.description,node.id].some(v=>String(v??'').toLowerCase().includes(query.trim().toLowerCase())))),[nodes,query,category]);
  const visibleIds = useMemo(()=>new Set(visible.map(n=>n.id)),[visible]);
  const selected = useMemo(()=>{
    const current=visible.find(n=>n.id===selectedId);if(current)return current;
    const degree=new Map();for(const e of edges){if(visibleIds.has(e.from)&&visibleIds.has(e.to)){degree.set(e.from,(degree.get(e.from)||0)+1);degree.set(e.to,(degree.get(e.to)||0)+1)}}
    return visible.reduce((best,n)=>!best||(degree.get(n.id)||0)>(degree.get(best.id)||0)?n:best,null);
  },[visible,visibleIds,selectedId,edges]);
  const byId = useMemo(()=>new Map(nodes.map(n=>[n.id,n])),[nodes]);
  const connected = useMemo(()=>selected ? [...new Set(edges.filter(e=>e.from===selected.id||e.to===selected.id).map(e=>e.from===selected.id?e.to:e.from))].filter(id=>id!==selected.id).map(id=>byId.get(id)).filter(Boolean):[],[selected,edges,byId]);
  const actualEdges = edges.filter(e=>byId.has(e.from)&&byId.has(e.to));
  const layout = useMemo(()=>focusLayout(nodes,edges,selected?.id,visibleIds,page),[nodes,edges,selected?.id,visibleIds,page]);
  useEffect(()=>{if(selected && selected.id!==selectedId)setSelectedId(selected.id)},[selected,selectedId,setSelectedId]);
  useEffect(()=>{setPage(0)},[selected?.id]);
  const selectRecord = id=>{setSelectedId(id);setPage(0);setTab('Overview');};
  return <section className="st-graph-view st-view-enter kg-reference" aria-label="Knowledge Graph explorer">
    <header className="kg-hero"><div className="kg-hero-title"><span className="kg-symbol"><Icon name="graph" size={32}/></span><div><span className="kg-kicker">WORKSPACE / INTELLIGENCE</span><h1>Knowledge Graph</h1><p>Explore relationships returned by your company-scoped knowledge APIs.</p></div></div><div className="kg-metrics"><div><Icon name="graph"/><strong>{nodes.length}</strong><small>Records</small></div><div><Icon name="book"/><strong>{nodes.filter(n=>n.group==='Knowledge').length}</strong><small>Sources / knowledge</small></div><div><Icon name="link"/><strong>{actualEdges.length}</strong><small>Relationships</small></div></div></header>
    <div className="st-graph-toolbar kg-toolbar"><label className="st-graph-search"><Icon name="search" size={16}/><input ref={searchRef} value={query} onChange={e=>{setQuery(e.target.value);setPage(0)}} placeholder="Search records, entities or sources…" aria-label="Search graph"/></label><div className="st-graph-categories" role="group" aria-label="Filter graph records">{categories.map(value=><button type="button" key={value} className={category===value?'is-active':''} onClick={()=>{setCategory(value);setPage(0)}}>{value}</button>)}</div>{onRefresh&&<button type="button" className="st-graph-refresh" onClick={onRefresh} disabled={refreshing}><Icon name="refresh" size={15}/>{refreshing?'Refreshing…':'Refresh'}</button>}<div className="st-graph-zoom"><button type="button" aria-label="Zoom out" onClick={()=>setZoom(v=>Math.max(.6,+(v-.1).toFixed(1)))}>−</button><span>{Math.round(zoom*100)}%</span><button type="button" aria-label="Zoom in" onClick={()=>setZoom(v=>Math.min(1.6,+(v+.1).toFixed(1)))}>+</button><button type="button" onClick={()=>setZoom(1)}>Reset</button></div></div>
    {banner}
    <div className="kg-workspace"><div className="kg-canvas"><div className="kg-canvas-head"><span><Icon name="graph" size={16}/> Focused relationships</span><label><span>Browse records</span><select aria-label="Browse matching graph records" value={selected?.id||''} onChange={e=>selectRecord(e.target.value)}>{!visible.length&&<option value="">No matching records</option>}{visible.map(n=><option key={n.id} value={n.id}>{n.title} · {n.subtitle||n.type} · {n.id.slice(-8)}</option>)}</select></label></div>
      <div className="kg-canvas-scroll" ref={canvasRef}><div className="kg-board" style={{width:`${800*scale}px`,height:`${layout.height*scale}px`}}><div className="kg-board-plane" style={{width:800,height:layout.height,transform:`scale(${scale})`}}><svg className="kg-lines" viewBox={`0 0 800 ${layout.height}`} aria-label="Returned relationships"><defs><linearGradient id={`${marker}-gradient`}><stop stopColor="#2ae7ee"/><stop offset="1" stopColor="#9a7bff"/></linearGradient><marker id={`${marker}-arrow`} viewBox="0 0 10 10" refX="8" refY="5" markerWidth="5" markerHeight="5" orient="auto"><path d="M0 0L10 5L0 10Z" fill="#7ddcfb"/></marker></defs>{layout.edges.map(e=><g key={e.key}><path d={e.d} stroke={`url(#${marker}-gradient)`} markerEnd={`url(#${marker}-arrow)`}/><title>{e.label}</title></g>)}</svg>{layout.nodes.map(n=><button type="button" key={n.id} title={`${n.title} — ${n.subtitle||n.type}`} aria-pressed={selected?.id===n.id} className={`kg-node kg-node--${n.tone} ${selected?.id===n.id?'is-selected':''}`} style={{left:n.x,top:n.y}} onClick={()=>selectRecord(n.id)}><span className="kg-node-icon"><Icon name={recordIcon(n)} size={22}/></span><span className="kg-node-copy"><small>{n.type}</small><strong>{n.title}</strong><span>{n.subtitle||n.id.slice(-8)}</span></span></button>)}{!selected&&<div className="kg-canvas-note">No matching records. Try another search or filter.</div>}{selected&&!layout.count&&<div className="kg-canvas-note">No connected records in this view. Select another record or explore neighbors.</div>}</div></div></div>
      <div className="kg-footer"><span>{visible.length} of {nodes.length} records · {layout.count} visible neighbors</span><div><button type="button" disabled={layout.page===0} onClick={()=>setPage(layout.page-1)}>Previous</button><span>{layout.page+1}/{layout.pages}</span><button type="button" disabled={layout.page+1>=layout.pages} onClick={()=>setPage(layout.page+1)}>Next</button></div></div><small className="kg-source-label">{sourceLabel} · Only server-returned links are displayed.</small></div>
      <div className="kg-inspector"><div className="kg-tabs" role="group" aria-label="Record detail views">{['Overview','Connected','Provenance'].map(t=><button type="button" key={t} aria-pressed={tab===t} onClick={()=>setTab(t)}>{t}</button>)}</div><GraphRecordDetails selectedNode={selected} connectedNodes={connected} onSelect={id=>{if(!visibleIds.has(id)){setCategory('All');setQuery('')}selectRecord(id)}} onExpand={onExpand} expanding={expandingId===selected?.id} expandError={expandError} tab={tab}/></div></div>
  </section>;
}
