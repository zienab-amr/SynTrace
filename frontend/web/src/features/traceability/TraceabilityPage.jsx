import { useMemo, useState } from 'react';
import useResource from './useResource.js';
import { EmptyState, ErrorState, ForbiddenState, LoadingState } from '../../components/common/StateViews.jsx';
import { classifyError, errorMessage, isSilentError } from '../../lib/errors.js';
import { isJiraKey } from '../shared/executionModel.js';
import { normalizeGraph, layoutGraph } from '../../components/Workspace/pages/KnowledgeGraph/knowledgeGraphService.js';
import * as api from './traceabilityService.js';
import './traceability.css';

const TABS = [['overview', 'Overview'], ['history', 'History'], ['jira', 'Jira'], ['github', 'GitHub evidence'], ['tests', 'Tests & defects'], ['coverage', 'Coverage'], ['impact', 'Impact'], ['delivery', 'Delivery'], ['graph', 'Graph']];
const DELIVERY_FILTERS = ['', 'delivered', 'in_progress', 'at_risk', 'not_started'];

function Pill({ value, tone }) {
  if (!value) return <span className="st-tr-pill is-none">—</span>;
  return <span className={`st-tr-pill ${tone ? `is-${tone}` : ''}`}>{String(value).replace(/_/g, ' ')}</span>;
}
const toneFor = (value) => { const v = String(value || '').toLowerCase(); if (/deliver|pass|covered|done|verified/.test(v)) return 'ok'; if (/fail|risk|reject|revok|block/.test(v)) return 'bad'; if (/partial|progress|unknown|pending|stale/.test(v)) return 'warn'; return ''; };

function Pager({ page, pageSize, total, onPage }) {
  const pages = Math.max(1, Math.ceil(total / pageSize));
  return <nav className="st-tr-pager" aria-label="Pagination"><button type="button" className="st-state__button" onClick={() => onPage(page - 1)} disabled={page <= 1}>Previous</button><span>Page {page} of {pages} · {total} total</span><button type="button" className="st-state__button" onClick={() => onPage(page + 1)} disabled={page >= pages}>Next</button></nav>;
}

function Section({ resource, children, emptyTitle, isEmpty }) {
  if (resource.status === 'loading') return <LoadingState/>;
  if (resource.status === 'forbidden') return <ForbiddenState title="Restricted" message="You do not have access to this part of the requirement." onRetry={resource.reload}/>;
  if (resource.status === 'notFound') return <EmptyState title="Not available" message="This data was not found or is outside your access."/>;
  if (resource.status === 'error') return <ErrorState error={resource.error} onRetry={resource.reload}/>;
  if (isEmpty) return <EmptyState title={emptyTitle}/>;
  return children;
}

/** Runs a mutation; on 409 reloads and tells the user. Never retries. */
function useMutation(reload, setNote) {
  return async (fn, okMessage) => {
    try { await fn(); setNote({ kind: 'ok', text: okMessage }); await reload(); }
    catch (error) {
      if (isSilentError(error)) return;
      if (classifyError(error) === 'conflict') { setNote({ kind: 'error', text: 'The requirement changed on the server (stale revision). It was reloaded; review it and try again.' }); await reload(); return; }
      setNote({ kind: 'error', text: errorMessage(error) });
    }
  };
}

function Overview({ requirement, delivery }) {
  const jiraDoneNotDelivered = /done|closed|resolved/i.test(requirement.jiraStatus || delivery.data?.jiraStatus || '') && delivery.data && !/deliver/i.test(delivery.data.status);
  return (
    <div className="st-tr-grid">
      {requirement.stale && <div className="st-wf-banner" role="status"><strong>Stale requirement version</strong><span>A newer approved version exists. Evidence linked to older versions may not apply.</span></div>}
      {jiraDoneNotDelivered && <div className="st-wf-banner" role="status"><strong>Jira Done is not Delivered</strong><span>Jira reports this work as done, but the delivery assessment is “{delivery.data.status || 'not delivered'}”. Delivery requires passing tests and valid evidence.</span></div>}
      {requirement.failedTests > 0 && <div className="st-wf-banner st-wf-banner--error" role="alert"><strong>{requirement.failedTests} failing test(s)</strong><span>Failing tests are reported even when Jira work is marked done.</span></div>}
      <dl className="st-tr-facts"><div><dt>Key</dt><dd dir="ltr">{requirement.stableKey || requirement.id}</dd></div><div><dt>Version</dt><dd>{requirement.version || '—'}</dd></div><div><dt>Delivery</dt><dd><Pill value={requirement.deliveryStatus} tone={toneFor(requirement.deliveryStatus)}/></dd></div><div><dt>Coverage</dt><dd>{requirement.coveragePercent != null ? `${requirement.coveragePercent}%` : '—'}</dd></div><div><dt>Jira status</dt><dd><Pill value={requirement.jiraStatus}/></dd></div></dl>
      {requirement.description && <p dir="auto" className="st-tr-desc">{requirement.description}</p>}
    </div>
  );
}

function History({ id }) {
  const r = useResource(() => api.getList(api.TRACE_PATHS.history(id), api.normalizers.history), [id]);
  return <Section resource={r} isEmpty={!r.data?.length} emptyTitle="No version history"><ol className="st-tr-list">{r.data?.map((h) => <li key={h.id || h.version}><strong>v{h.version}</strong><span dir="auto">{h.summary}</span><small>{h.actor} {h.at && `· ${new Date(h.at).toLocaleString()}`}</small></li>)}</ol></Section>;
}

function JiraTab({ id, revision, canEdit, setNote }) {
  const links = useResource(() => api.getList(api.TRACE_PATHS.jiraLinks(id), api.normalizers.jiraLink), [id]);
  const tree = useResource(() => api.getList(api.TRACE_PATHS.jiraHierarchy(id), api.normalizers.jiraLink), [id]);
  const [key, setKey] = useState('');
  const run = useMutation(links.reload, setNote);
  const valid = isJiraKey(key.trim().toUpperCase());
  return (
    <div className="st-tr-grid">
      {canEdit && <form className="st-tr-form" onSubmit={(e) => { e.preventDefault(); if (valid) run(() => api.addJiraLink(id, { issueKey: key.trim().toUpperCase(), revision }), 'Jira link added.').then(() => setKey('')); }}><label className="st-wf-field">Link a Jira issue<input type="text" dir="ltr" value={key} onChange={(e) => setKey(e.target.value)} placeholder="ERP-142"/></label><button type="submit" className="st-wf-button st-wf-button--primary" disabled={!valid}>Add link</button></form>}
      <Section resource={links} isEmpty={!links.data?.length} emptyTitle="No Jira links"><ul className="st-tr-list">{links.data?.map((l) => <li key={l.id || l.key}><strong dir="ltr">{l.url ? <a href={l.url} target="_blank" rel="noopener noreferrer">{l.key}</a> : l.key}</strong><span dir="auto">{l.missing ? 'Issue not found in Jira (link may be broken)' : l.summary}</span><Pill value={l.missing ? 'missing' : l.status} tone={l.missing ? 'bad' : ''}/>{canEdit && <button type="button" className="st-wf-button st-wf-button--danger" onClick={() => run(() => api.removeJiraLink(id, l.id, revision), 'Link removed.')}>Remove</button>}</li>)}</ul></Section>
      <h4>Hierarchy</h4>
      <Section resource={tree} isEmpty={!tree.data?.length} emptyTitle="No hierarchy returned"><ul className="st-tr-list">{tree.data?.map((n) => <li key={n.key}><strong dir="ltr">{n.key}</strong><span dir="auto">{n.summary}</span><small>{n.type}{n.parentKey ? ` · child of ${n.parentKey}` : ''}</small></li>)}</ul></Section>
    </div>
  );
}

function GithubTab({ id, revision, canEdit, setNote }) {
  const links = useResource(() => api.getList(api.TRACE_PATHS.githubLinks(id), api.normalizers.githubLink), [id]);
  const [picker, setPicker] = useState({ open: false, kind: 'pull_request', q: '', items: [], next: null, busy: false, error: '' });
  const run = useMutation(links.reload, setNote);
  const search = async (cursor = '') => {
    setPicker((p) => ({ ...p, busy: true, error: '' }));
    try { const r = await api.searchGithubCandidates(id, { q: picker.q, kind: picker.kind, cursor }); setPicker((p) => ({ ...p, items: cursor ? [...p.items, ...r.items] : r.items, next: r.nextCursor, busy: false })); }
    catch (error) { if (!isSilentError(error)) setPicker((p) => ({ ...p, busy: false, error: errorMessage(error) })); }
  };
  return (
    <div className="st-tr-grid">
      {links.data?.some((l) => l.revoked) && <div className="st-wf-banner st-wf-banner--error" role="alert"><strong>Evidence access revoked</strong><span>Some linked repository evidence is no longer accessible. It does not count toward delivery.</span></div>}
      <Section resource={links} isEmpty={!links.data?.length} emptyTitle="No GitHub evidence linked"><ul className="st-tr-list">{links.data?.map((l) => <li key={l.id || l.ref}><strong dir="ltr">{l.revoked ? `${l.kind} ${l.ref}` : (l.url ? <a href={l.url} target="_blank" rel="noopener noreferrer">{l.kind} {l.ref}</a> : `${l.kind} ${l.ref}`)}</strong><span dir="auto">{l.revoked ? 'Access revoked' : l.title}</span><small dir="ltr">{l.repository}</small><Pill value={l.revoked ? 'revoked' : l.state} tone={l.revoked ? 'bad' : ''}/>{canEdit && <button type="button" className="st-wf-button st-wf-button--danger" onClick={() => run(() => api.removeGithubLink(id, l.id, revision), 'Evidence unlinked.')}>Unlink</button>}</li>)}</ul></Section>
      {canEdit && <section className="st-wf-section"><h3>Evidence picker</h3>
        <div className="st-wf-row"><select value={picker.kind} onChange={(e) => setPicker({ ...picker, kind: e.target.value, items: [] })} aria-label="Evidence type"><option value="pull_request">Pull requests</option><option value="commit">Commits</option></select><input type="search" value={picker.q} onChange={(e) => setPicker({ ...picker, q: e.target.value })} onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); search(); } }} placeholder="Search…" aria-label="Search evidence"/><button type="button" className="st-wf-button" onClick={() => search()} disabled={picker.busy}>{picker.busy ? 'Searching…' : 'Search'}</button></div>
        {picker.error && <p className="st-ledger__error" role="alert">{picker.error}</p>}
        <ul className="st-tr-list">{picker.items.map((c) => <li key={c.id || c.ref}><strong dir="ltr">{c.ref}</strong><span dir="auto">{c.title}</span><small dir="ltr">{c.repository}</small><button type="button" className="st-wf-button" onClick={() => run(() => api.addGithubLink(id, { candidateId: c.id, kind: c.kind, ref: c.ref, revision }), 'Evidence linked.')}>Link</button></li>)}</ul>
        {picker.next && <button type="button" className="st-wf-button" onClick={() => search(picker.next)} disabled={picker.busy}>Load more</button>}</section>}
    </div>
  );
}

function TestsTab({ id, revision, canEdit, setNote }) {
  const tests = useResource(() => api.getList(api.TRACE_PATHS.testCases(id), api.normalizers.testCase), [id]);
  const defects = useResource(() => api.getList(api.TRACE_PATHS.defects(id), api.normalizers.defect), [id]);
  const [title, setTitle] = useState('');
  const [defectKey, setDefectKey] = useState('');
  const run = useMutation(async () => { await Promise.all([tests.reload(), defects.reload()]); }, setNote);
  return (
    <div className="st-tr-grid">
      <Section resource={tests} isEmpty={!tests.data?.length} emptyTitle="No test cases"><ul className="st-tr-list">{tests.data?.map((t) => <li key={t.id}><strong dir="auto">{t.title}</strong><Pill value={t.lastResult} tone={toneFor(t.lastResult)}/><small>Retest: {t.retest || '—'}</small>{canEdit && <span className="st-wf-row">{['passed', 'failed'].map((result) => <button key={result} type="button" className="st-wf-button" onClick={() => run(() => api.recordExecution(id, t.id, { result }), `Execution recorded: ${result}.`)}>Record {result}</button>)}</span>}</li>)}</ul></Section>
      {canEdit && <form className="st-tr-form" onSubmit={(e) => { e.preventDefault(); if (title.trim()) run(() => api.createTestCase(id, { title: title.trim(), revision }), 'Test case created.').then(() => setTitle('')); }}><label className="st-wf-field">New test case<input type="text" dir="auto" maxLength={300} value={title} onChange={(e) => setTitle(e.target.value)}/></label><button type="submit" className="st-wf-button st-wf-button--primary" disabled={!title.trim()}>Add</button></form>}
      <h4>Defects</h4>
      <Section resource={defects} isEmpty={!defects.data?.length} emptyTitle="No linked defects"><ul className="st-tr-list">{defects.data?.map((d) => <li key={d.id || d.key}><strong dir="ltr">{d.url ? <a href={d.url} target="_blank" rel="noopener noreferrer">{d.key}</a> : d.key}</strong><span dir="auto">{d.summary}</span><Pill value={d.status}/><small>Retest: {d.retest || '—'}</small></li>)}</ul></Section>
      {canEdit && <form className="st-tr-form" onSubmit={(e) => { e.preventDefault(); const k = defectKey.trim().toUpperCase(); if (isJiraKey(k)) run(() => api.linkDefect(id, { issueKey: k, revision }), 'Defect linked.').then(() => setDefectKey('')); }}><label className="st-wf-field">Link defect<input type="text" dir="ltr" value={defectKey} onChange={(e) => setDefectKey(e.target.value)} placeholder="BUG-88"/></label><button type="submit" className="st-wf-button" disabled={!isJiraKey(defectKey.trim().toUpperCase())}>Link</button></form>}
    </div>
  );
}

function CoverageTab({ id }) {
  const r = useResource(() => api.getCoverage(id), [id]);
  return <Section resource={r}>{r.data && <div className="st-tr-grid">{r.data.partial && <div className="st-wf-banner" role="status"><strong>Partial or restricted coverage</strong><span>Some evidence is hidden from your account or unavailable, so this number may understate coverage.</span></div>}<dl className="st-tr-facts"><div><dt>Coverage</dt><dd>{r.data.percent != null ? `${r.data.percent}%` : 'Not reported'}</dd></div><div><dt>Status</dt><dd><Pill value={r.data.status} tone={toneFor(r.data.status)}/></dd></div><div><dt>Covered</dt><dd>{r.data.covered} / {r.data.total}</dd></div></dl>{r.data.notes.length > 0 && <ul className="st-tr-list">{r.data.notes.map((n) => <li key={n} dir="auto">{n}</li>)}</ul>}</div>}</Section>;
}
function ImpactTab({ id }) {
  const r = useResource(() => api.getImpact(id), [id]);
  return <Section resource={r} isEmpty={r.data && !r.data.items.length && !r.data.summary} emptyTitle="No change impact">{r.data && <div className="st-tr-grid">{r.data.partial && <div className="st-wf-banner" role="status">Impact analysis is partial for your access level.</div>}<p dir="auto">{r.data.summary} {r.data.level && <Pill value={r.data.level} tone={toneFor(r.data.level)}/>}</p><ul className="st-tr-list">{r.data.items.map((i) => <li key={`${i.kind}-${i.ref}`}><strong dir="ltr">{i.kind} {i.ref}</strong><span dir="auto">{i.reason}</span></li>)}</ul></div>}</Section>;
}

function DeliveryTab({ id, canDecide, setNote }) {
  const r = useResource(() => api.getDelivery(id), [id]);
  const [note, setLocalNote] = useState('');
  const run = useMutation(r.reload, setNote);
  const d = r.data;
  return <Section resource={r}>{d && <div className="st-tr-grid">
    <dl className="st-tr-facts"><div><dt>Delivery (backend)</dt><dd><Pill value={d.status} tone={toneFor(d.status)}/></dd></div><div><dt>Jira status</dt><dd><Pill value={d.jiraStatus}/></dd></div></dl>
    {d.assessment && <p dir="auto">{d.assessment}</p>}
    {d.reasons.length > 0 && <ul className="st-wf-blockers">{d.reasons.map((x) => <li key={x} dir="auto">{x}</li>)}</ul>}
    <h4>Reviewer decisions</h4>
    <ul className="st-tr-list">{d.decisions.map((x) => <li key={x.id} className={x.invalidated ? 'is-invalid' : ''}><strong>{x.decision}</strong><span dir="auto">{x.note}</span><small>{x.reviewer} {x.at && `· ${new Date(x.at).toLocaleString()}`}</small>{x.invalidated && <Pill value="invalidated: evidence changed" tone="warn"/>}</li>)}{!d.decisions.length && <li>No decisions yet.</li>}</ul>
    {canDecide && d.canDecide && <section className="st-wf-section"><h3>Record a decision</h3><p>A decision applies to the evidence as it is now. If evidence changes later, the decision is invalidated automatically.</p><label className="st-wf-field">Note<textarea dir="auto" rows={2} maxLength={1000} value={note} onChange={(e) => setLocalNote(e.target.value)}/></label><div className="st-wf-row">{['approved', 'rejected', 'needs_changes'].map((decision) => <button key={decision} type="button" className={`st-wf-button ${decision === 'approved' ? 'st-wf-button--primary' : ''}`} onClick={() => run(() => api.submitDecision(id, { decision, note, evidenceRevision: d.revision }), 'Decision recorded.').then(() => setLocalNote(''))}>{decision.replace('_', ' ')}</button>)}</div></section>}
  </div>}</Section>;
}

function GraphTab({ id }) {
  const r = useResource(async () => layoutGraph(normalizeGraph(await api.getGraph(id))), [id]);
  const [selected, setSelected] = useState('');
  const view = r.data;
  const node = view?.nodes.find((n) => n.id === selected);
  return <Section resource={r} isEmpty={view && !view.nodes.length} emptyTitle="No graph data">{view && <div className="st-tr-graph"><div className="st-tr-graph__canvas"><svg viewBox={`0 0 1040 ${view.graphHeight}`} role="img" aria-label="Traceability graph" preserveAspectRatio="xMidYMin meet">{view.edges.map((e) => <path key={`${e.from}-${e.to}-${e.label}`} d={e.d} fill="none" stroke="currentColor" strokeOpacity=".35" strokeWidth="1.5"/>)}{view.nodes.map((n) => <g key={n.id} transform={`translate(${n.x - 86},${n.y - 26})`} className={`st-tr-node ${selected === n.id ? 'is-selected' : ''}`} tabIndex={0} role="button" aria-label={`${n.type}: ${n.title}`} onClick={() => setSelected(n.id)} onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); setSelected(n.id); } }}><rect width="172" height="52" rx="10"/><text x="10" y="21" className="t">{n.title.slice(0, 22)}</text><text x="10" y="39" className="s">{n.type}</text></g>)}</svg></div>
    <aside className="st-tr-graph__details" aria-live="polite">{node ? <><h4 dir="auto">{node.title}</h4><p>{node.type}</p><p dir="auto">{node.description}</p>{node.url && <a href={node.url} target="_blank" rel="noopener noreferrer">Open source</a>}</> : <p>Select a node to see its details.</p>}</aside></div>}</Section>;
}

function Detail({ id, perms, onBack }) {
  const req = useResource(() => api.getRequirement(id), [id]);
  const delivery = useResource(() => api.getDelivery(id), [id]);
  const [tab, setTab] = useState('overview');
  const [note, setNote] = useState(null);
  const r = req.data;
  if (req.status === 'loading') return <LoadingState label="Loading requirement…"/>;
  if (req.status === 'forbidden') return <ForbiddenState message="You do not have access to this requirement."/>;
  if (req.status === 'notFound') return <EmptyState title="Requirement not found" message="It may have been removed or is outside your access." action={<button type="button" className="st-state__button" onClick={onBack}>Back</button>}/>;
  if (req.status === 'error') return <ErrorState error={req.error} onRetry={req.reload}/>;
  const panel = { overview: <Overview requirement={r} delivery={delivery}/>, history: <History id={id}/>, jira: <JiraTab id={id} revision={r.revision} canEdit={perms.edit} setNote={setNote}/>, github: <GithubTab id={id} revision={r.revision} canEdit={perms.edit} setNote={setNote}/>, tests: <TestsTab id={id} revision={r.revision} canEdit={perms.edit} setNote={setNote}/>, coverage: <CoverageTab id={id}/>, impact: <ImpactTab id={id}/>, delivery: <DeliveryTab id={id} canDecide={perms.decide} setNote={setNote}/>, graph: <GraphTab id={id}/> }[tab];
  return (
    <div className="st-tr-detail">
      <button type="button" className="st-state__button" onClick={onBack}>← Requirements</button>
      <h2 dir="auto">{r.title}</h2>
      <div role="tablist" aria-label="Requirement sections" className="st-notif-tabs st-tr-tabs">{TABS.map(([k, label]) => <button key={k} role="tab" type="button" aria-selected={tab === k} className={tab === k ? 'is-active' : ''} onClick={() => { setTab(k); setNote(null); }}>{label}</button>)}</div>
      {note && <div className={`st-wf-banner ${note.kind === 'error' ? 'st-wf-banner--error' : ''}`} role={note.kind === 'error' ? 'alert' : 'status'}>{note.text}</div>}
      <div role="tabpanel">{panel}</div>
    </div>
  );
}

function Matrix({ onOpen }) {
  const [state, setState] = useState({ page: 1, q: '' });
  const r = useResource(() => api.getMatrix({ page: state.page, q: state.q }), [state.page, state.q]);
  return <div className="st-tr-grid"><label className="st-wf-field">Filter<input type="search" value={state.q} onChange={(e) => setState({ page: 1, q: e.target.value })} placeholder="Search the matrix…"/></label>
    <Section resource={r} isEmpty={!r.data?.items.length} emptyTitle="No matrix rows"><div className="st-tr-scroll"><table className="st-tr-table"><thead><tr><th>Requirement</th><th>Jira</th><th>GitHub</th><th>Tests</th><th>Defects</th><th>Delivery</th></tr></thead><tbody>{r.data?.items.map((m) => <tr key={m.id}><td><button type="button" className="st-bell__link" onClick={() => onOpen(m.id)} dir="auto">{m.stableKey || m.title}</button></td><td>{m.jiraLinks}</td><td>{m.githubLinks}</td><td>{m.tests}{m.failedTests ? ` (${m.failedTests} failing)` : ''}</td><td>{m.defects}</td><td><Pill value={m.deliveryStatus} tone={toneFor(m.deliveryStatus)}/></td></tr>)}</tbody></table></div>{r.data && <Pager page={state.page} pageSize={r.data.pageSize || 25} total={r.data.total} onPage={(p) => setState({ ...state, page: p })}/>}</Section></div>;
}

export default function TraceabilityPage({ permissions }) {
  const perms = useMemo(() => ({ edit: permissions.canEdit, decide: permissions.canDecide }), [permissions.canEdit, permissions.canDecide]);
  const [mode, setMode] = useState('catalog');
  const [openId, setOpenId] = useState('');
  const [filters, setFilters] = useState({ q: '', status: '', page: 1 });
  const list = useResource(() => api.listRequirements({ ...filters }), [filters.q, filters.status, filters.page]);
  const open = (id) => { setOpenId(id); setMode('detail'); };
  return (
    <div className="st-tr st-view-enter">
      <header className="st-tr-head"><div><span className="st-eyebrow">TRACEABILITY ENGINE</span><h1>Requirements traceability</h1><p>Approved requirements, their Jira work, GitHub evidence, tests and delivery assessment. Every status comes from the backend.</p></div>
        <div className="st-notif-tabs" role="tablist" aria-label="View">{[['catalog', 'Catalog'], ['matrix', 'Matrix']].map(([k, label]) => <button key={k} type="button" role="tab" aria-selected={mode === k} className={mode === k ? 'is-active' : ''} onClick={() => setMode(k)}>{label}</button>)}</div></header>
      {mode === 'detail' && <Detail id={openId} perms={perms} onBack={() => setMode('catalog')}/>}
      {mode === 'matrix' && <Matrix onOpen={open}/>}
      {mode === 'catalog' && <div className="st-tr-grid">
        <div className="st-wf-row"><label className="st-wf-field">Search<input type="search" value={filters.q} onChange={(e) => setFilters({ ...filters, q: e.target.value, page: 1 })} placeholder="Requirement key or title"/></label>
          <label className="st-wf-field">Delivery<select value={filters.status} onChange={(e) => setFilters({ ...filters, status: e.target.value, page: 1 })}>{DELIVERY_FILTERS.map((v) => <option key={v} value={v}>{v ? v.replace('_', ' ') : 'All'}</option>)}</select></label></div>
        <Section resource={list} isEmpty={!list.data?.items.length} emptyTitle="No approved requirements" >
          <ul className="st-tr-list st-tr-catalog">{list.data?.items.map((item) => <li key={item.id}><button type="button" className="st-tr-row" onClick={() => open(item.id)}><strong dir="ltr">{item.stableKey || item.id}</strong><span dir="auto">{item.title}</span><Pill value={item.deliveryStatus} tone={toneFor(item.deliveryStatus)}/>{item.stale && <Pill value="stale" tone="warn"/>}{item.failedTests > 0 && <Pill value={`${item.failedTests} failing`} tone="bad"/>}{item.restricted && <Pill value="partial" tone="warn"/>}</button></li>)}</ul>
          {list.data && <Pager page={filters.page} pageSize={list.data.pageSize || 25} total={list.data.total} onPage={(p) => setFilters({ ...filters, page: p })}/>}
        </Section></div>}
    </div>
  );
}
