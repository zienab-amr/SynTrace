import { useEffect, useMemo, useRef, useState } from 'react';
import { EmptyState, ErrorState, ForbiddenState, LoadingState } from '../../components/common/StateViews.jsx';
import { layoutGraph } from '../../components/Workspace/pages/KnowledgeGraph/knowledgeGraphService.js';
import * as api from './traceabilityService.js';
import useResource from './useResource.js';
import { clearStableRequestId, getStableRequestId } from '../../lib/requestIdempotency.js';
import './traceability.css';

const projectIdOf = (project) => String(project?.projectId ?? project?.ProjectId ?? project?.id ?? project?.Id ?? '');
const projectNameOf = (project) => String(project?.projectName ?? project?.ProjectName ?? project?.name ?? project?.Name ?? projectIdOf(project));
const showDate = (value) => value ? new Date(value).toLocaleString() : '—';
const display = (value) => value === null || value === undefined || value === '' ? '—' : String(value);
const percent = (value) => value === null || value === undefined ? 'Not reported' : `${value}%`;

function Resource({ resource, emptyTitle, emptyDescription, children }) {
  if (resource.status === 'loading') return <LoadingState label="Loading traceability data…"/>;
  if (resource.status === 'forbidden') return <ForbiddenState title="Restricted evidence" message="The backend did not authorize this project evidence. No cached result is shown."/>;
  if (resource.status === 'notFound') return <EmptyState title={emptyTitle || 'Evidence not found'} description={emptyDescription || 'The requested records are no longer available in this project.'}/>;
  if (resource.status === 'error') return <ErrorState error={resource.error} onRetry={resource.reload}/>;
  if (resource.data?.items && resource.data.items.length === 0) return <EmptyState title={emptyTitle || 'No evidence yet'} description={emptyDescription || 'The backend has not returned any records for this section.'}/>;
  return children;
}

function Count({ label, value }) {
  return <div className="st-tr-count"><span>{label}</span><strong>{display(value)}</strong></div>;
}

function Pager({ page, pageSize, total, onPage }) {
  const pages = Math.max(1, Math.ceil((total || 0) / Math.max(1, pageSize || 1)));
  return <div className="st-tr-pager"><span>Page {page} of {pages} · {total} records</span><div><button type="button" disabled={page <= 1} onClick={() => onPage(page - 1)}>Previous</button><button type="button" disabled={page >= pages} onClick={() => onPage(page + 1)}>Next</button></div></div>;
}

function Matrix({ projectId, onOpen }) {
  const [state, setState] = useState({ page: 1, q: '' });
  const resource = useResource(() => api.getMatrix({ projectId, page: state.page, q: state.q }), [projectId, state.page, state.q]);
  return <section className="st-tr-grid">
    <div className="st-wf-row"><label className="st-wf-field">Search matrix<input type="search" value={state.q} onChange={(event) => setState({ ...state, q: event.target.value, page: 1 })} placeholder="Requirement text or identity"/></label></div>
    <Resource resource={resource} emptyTitle="No traceability matrix rows" emptyDescription="Approved requirements will appear here when the backend has indexed them.">
      <div className="st-tr-matrix">{resource.data.items.map((row) => (
        <button type="button" className="st-tr-matrix-row" key={row.id} onClick={() => onOpen(row.id)}>
          <div className="st-tr-matrix-main"><span className="st-tr-key">{row.stableKey}</span><strong dir="auto">{row.title}</strong><small>{row.sourceTitle} · source v{row.sourceVersion}</small></div>
          <div className="st-tr-matrix-metrics">
            <div><small>Jira</small><strong>{row.jira.linkedWorkItems ?? '—'} linked</strong><span>{row.jira.doneWorkItems ?? '—'} done · {row.jira.openWorkItems ?? '—'} open</span></div>
            <div><small>GitHub</small><strong>{row.github.state || 'Not reported'}</strong><span>{row.github.confirmedCommits ?? '—'} commits · {row.github.confirmedPullRequests ?? '—'} PRs</span></div>
            <div><small>Testing</small><strong>{row.testing.state || 'Not reported'}</strong><span>{row.testing.reportedPassed} passed · {row.testing.reportedFailed} failed</span></div>
            <div><small>Delivery evaluation</small><strong>{row.deliveryEvaluationState || 'Not evaluated'}</strong><span>{row.latestDecision ? `${row.latestDecision.decision} · ${row.latestDecision.matchesCurrent ? 'current evidence' : 'prior evidence'}` : 'No recorded decision'}</span></div>
          </div>
        </button>
      ))}</div>
      <Pager page={resource.data.page} pageSize={resource.data.pageSize} total={resource.data.total} onPage={(page) => setState({ ...state, page })}/>
    </Resource>
  </section>;
}

function HistoryTab({ id, projectId }) {
  const resource = useResource(() => api.getHistory(id, projectId), [id, projectId]);
  return <Resource resource={resource} emptyTitle="No version history"><div className="st-tr-list">{resource.data.items.map((item) => <article className="st-tr-card" key={`${item.sourceVersion}-${item.evidenceId}`}><div className="st-tr-card-head"><strong>Source version {item.sourceVersion}</strong><span>{showDate(item.approvedAt)}</span></div><p dir="auto">{item.title}</p><blockquote dir="auto">{item.description}</blockquote><small>Evidence: {item.evidenceId}</small></article>)}</div></Resource>;
}

function JiraTab({ id, projectId, evidenceId, canEdit }) {
  const links = useResource(() => api.getJiraLinks(id, projectId), [id, projectId]);
  const hierarchy = useResource(() => api.getJiraHierarchy(id, projectId), [id, projectId]);
  const [issueKey, setIssueKey] = useState('');
  const [busy, setBusy] = useState('');
  const [error, setError] = useState('');
  const add = async () => {
    if (!evidenceId || !/^[A-Z][A-Z0-9_]+-\d+$/i.test(issueKey.trim())) return;
    setBusy('add'); setError('');
    try { await api.addJiraLink(id, projectId, { issueKey: issueKey.trim().toUpperCase(), evidenceId }); setIssueKey(''); await links.reload(); await hierarchy.reload(); }
    catch (err) { setError(err?.status === 409 ? 'The requirement evidence changed. Refresh the requirement before linking again.' : err?.message || 'Jira link could not be saved.'); await links.reload(); }
    finally { setBusy(''); }
  };
  const remove = async (link) => {
    if (!window.confirm(`Remove Jira link ${link.key}?`)) return;
    setBusy(link.id); setError('');
    try { await api.removeJiraLink(id, projectId, link.id, evidenceId); await links.reload(); await hierarchy.reload(); }
    catch (err) { setError(err?.status === 409 ? 'The requirement evidence changed. Latest links were reloaded.' : err?.message || 'Jira link could not be removed.'); await links.reload(); }
    finally { setBusy(''); }
  };
  return <div className="st-tr-grid">
    {canEdit && <div className="st-wf-row"><label className="st-wf-field">Jira issue key<input dir="ltr" value={issueKey} onChange={(event) => setIssueKey(event.target.value.toUpperCase())} placeholder="SYN-142" maxLength={64}/></label><button type="button" className="st-wf-button st-wf-button--primary" onClick={add} disabled={!evidenceId || !issueKey.trim() || Boolean(busy)}>Link issue</button></div>}
    {error && <div className="st-wf-banner st-wf-banner--error" role="alert">{error}</div>}
    <section className="st-tr-section"><h3>Linked Jira work items</h3><Resource resource={links} emptyTitle="No Jira links"><div className="st-tr-list">{links.data.items.map((link) => <article className="st-tr-card" key={link.id}><div className="st-tr-card-head"><strong dir="ltr">{link.key}</strong><span>{link.state || link.status}</span></div><p>{link.summary || link.type}</p>{link.url && <a href={link.url} target="_blank" rel="noreferrer">Open in Jira</a>}{canEdit && <button type="button" className="st-wf-button st-wf-button--danger" onClick={() => remove(link)} disabled={Boolean(busy)}>{busy === link.id ? 'Removing…' : 'Remove link'}</button>}</article>)}</div></Resource></section>
    <section className="st-tr-section"><h3>Jira hierarchy</h3><Resource resource={hierarchy} emptyTitle="No hierarchy data"><div className="st-tr-list">{hierarchy.data.nodes.map((node, index) => <article className="st-tr-card" key={node.key || node.id || index}><strong dir="ltr">{node.key || node.issueKey || node.id}</strong><p>{node.summary || node.title}</p><small>{node.type || node.issueType} · {node.status}</small></article>)}</div>{hierarchy.data.limited && <small>The backend limited the returned hierarchy depth.</small>}</Resource></section>
  </div>;
}

function GitHubTab({ id, projectId, evidenceId, canEdit }) {
  const links = useResource(() => api.getGitHubLinks(id, projectId), [id, projectId]);
  const [kind, setKind] = useState('pull_request');
  const [offset, setOffset] = useState(0);
  const [candidates, setCandidates] = useState({ status: 'idle', data: null, error: null });
  const [busy, setBusy] = useState('');
  const [error, setError] = useState('');
  const loadCandidates = async (nextOffset = 0) => {
    setCandidates((current) => ({ ...current, status: 'loading', error: null }));
    try {
      const data = await api.searchGithubCandidates(id, projectId, { kind, offset: nextOffset });
      setCandidates({ status: 'ready', data, error: null }); setOffset(nextOffset);
    } catch (err) { setCandidates({ status: err?.status === 403 ? 'forbidden' : 'error', data: null, error: err }); }
  };
  const link = async (candidate) => {
    setBusy(candidate.entityId); setError('');
    try { await api.addGithubLink(id, projectId, { candidate, evidenceId }); await links.reload(); await loadCandidates(offset); }
    catch (err) { setError(err?.status === 409 ? 'The GitHub source version changed. Reload candidates before linking.' : err?.message || 'GitHub evidence could not be linked.'); await links.reload(); }
    finally { setBusy(''); }
  };
  const remove = async (item) => {
    if (!window.confirm(`Remove ${item.title || item.ref}?`)) return;
    setBusy(item.id); setError('');
    try { await api.removeGithubLink(id, projectId, item.id, evidenceId); await links.reload(); }
    catch (err) { setError(err?.status === 409 ? 'The requirement evidence changed. Latest links were reloaded.' : err?.message || 'GitHub link could not be removed.'); await links.reload(); }
    finally { setBusy(''); }
  };
  return <div className="st-tr-grid">
    <section className="st-tr-section"><h3>Linked GitHub evidence</h3><Resource resource={links} emptyTitle="No GitHub evidence linked"><div className="st-tr-list">{links.data.items.map((item) => <article className="st-tr-card" key={item.id}><div className="st-tr-card-head"><strong>{item.title || item.ref}</strong><span>{item.kind} · {item.repository}</span></div><small>{item.state} · confirmed source v{item.confirmedSourceVersion} · current source v{item.currentSourceVersion}{item.activityState ? ` · ${item.activityState}` : ''}</small>{item.url && <a href={item.url} target="_blank" rel="noreferrer">Open GitHub evidence</a>}{canEdit && <button type="button" className="st-wf-button st-wf-button--danger" onClick={() => remove(item)} disabled={Boolean(busy)}>Remove link</button>}</article>)}</div></Resource></section>
    {canEdit && <section className="st-tr-section"><h3>Authorized GitHub evidence picker</h3><div className="st-wf-row"><label className="st-wf-field">Evidence type<select value={kind} onChange={(event) => { setKind(event.target.value); setOffset(0); setCandidates({ status: 'idle', data: null, error: null }); }}><option value="pull_request">Pull requests</option><option value="commit">Commits</option><option value="file">Files</option></select></label><button type="button" className="st-wf-button" onClick={() => loadCandidates(0)} disabled={candidates.status === 'loading'}>Load candidates</button></div>
      {candidates.status === 'loading' && <LoadingState label="Loading authorized candidates…"/>}
      {candidates.status === 'forbidden' && <ForbiddenState title="GitHub evidence restricted" message="The backend did not authorize these repository candidates."/>}
      {candidates.status === 'error' && <ErrorState error={candidates.error} onRetry={() => loadCandidates(offset)}/>}
      {candidates.data && <><div className="st-tr-list">{candidates.data.items.map((candidate) => <article className="st-tr-card" key={`${candidate.bindingId}-${candidate.entityId}`}><strong>{candidate.label || candidate.entityId}</strong><small>{candidate.repository} · {candidate.kind} · source v{candidate.gitHubSourceVersion}</small><button type="button" className="st-wf-button st-wf-button--primary" onClick={() => link(candidate)} disabled={Boolean(busy)}>{busy === candidate.entityId ? 'Linking…' : 'Link evidence'}</button></article>)}</div>{candidates.data.nextOffset != null && <button type="button" className="st-wf-button" onClick={() => loadCandidates(candidates.data.nextOffset)} disabled={candidates.status === 'loading'}>Load more candidates</button>}</>}
    </section>}
    {error && <div className="st-wf-banner st-wf-banner--error" role="alert">{error}</div>}
  </div>;
}

function TestsTab({ id, projectId, evidenceId, canEdit, canLinkDefect }) {
  const cases = useResource(() => api.getTestCases(id, projectId), [id, projectId]);
  const defects = useResource(() => api.getDefects(id, projectId), [id, projectId]);
  const [form, setForm] = useState({ title: '', steps: '', expectedResult: '' });
  const [execution, setExecution] = useState({ caseId: '', outcome: 'passed', observedResult: '', evidenceNote: '' });
  const [defectKey, setDefectKey] = useState('');
  const [defectExecutionId, setDefectExecutionId] = useState('');
  const [selectedCase, setSelectedCase] = useState('');
  const [busy, setBusy] = useState('');
  const [error, setError] = useState('');
  const [uncertain, setUncertain] = useState({ create: null, record: null });
  const pendingIds = useRef(new Map());
  const executions = useResource(() => selectedCase ? api.getTestExecutions(id, selectedCase, projectId) : Promise.resolve({ items: [] }), [id, selectedCase, projectId]);
  const create = async () => {
    if (!evidenceId || !form.title.trim() || !form.steps.trim() || !form.expectedResult.trim()) return;
    const currentPayload = { evidenceId, title: form.title.trim(), steps: form.steps.trim(), expectedResult: form.expectedResult.trim() };
    const payload = uncertain.create?.payload || currentPayload;
    const idempotency = uncertain.create?.idempotency || getStableRequestId(pendingIds.current, 'create-test-case', payload, api.createRequestId);
    setBusy('create'); setError('');
    try {
      await api.createTestCase(id, projectId, { ...payload, requestId: idempotency.requestId });
      clearStableRequestId(pendingIds.current, idempotency);
      setUncertain((current) => ({ ...current, create: null }));
      setForm({ title: '', steps: '', expectedResult: '' }); await cases.reload();
    } catch (err) {
      if (err?.status === 409) {
        clearStableRequestId(pendingIds.current, idempotency);
        setUncertain((current) => ({ ...current, create: null }));
      } else setUncertain((current) => ({ ...current, create: { idempotency, payload } }));
      setError(err?.status === 409 ? 'The requirement evidence changed. Latest test cases were reloaded; review before creating a new attempt.' : 'The test-case outcome may be unknown. Retry the same request, or inspect the refreshed list before unlocking a different request.'); await cases.reload();
    } finally { setBusy(''); }
  };
  const record = async () => {
    if (!execution.caseId || !execution.observedResult.trim() || !execution.evidenceNote.trim()) return;
    const currentPayload = { evidenceId, caseId: execution.caseId, outcome: execution.outcome, observedResult: execution.observedResult.trim(), evidenceNote: execution.evidenceNote.trim() };
    const payload = uncertain.record?.payload || currentPayload;
    const idempotency = uncertain.record?.idempotency || getStableRequestId(pendingIds.current, 'record-test-execution', payload, api.createRequestId);
    setBusy('record'); setError('');
    try {
      await api.recordExecution(id, payload.caseId, projectId, { ...payload, requestId: idempotency.requestId });
      clearStableRequestId(pendingIds.current, idempotency);
      setUncertain((current) => ({ ...current, record: null }));
      setExecution({ caseId: '', outcome: 'passed', observedResult: '', evidenceNote: '' }); await cases.reload();
    } catch (err) {
      if (err?.status === 409) {
        clearStableRequestId(pendingIds.current, idempotency);
        setUncertain((current) => ({ ...current, record: null }));
      } else setUncertain((current) => ({ ...current, record: { idempotency, payload } }));
      setError(err?.status === 409 ? 'The requirement evidence changed. Latest test cases were reloaded; review before creating a new attempt.' : 'The execution outcome may be unknown. Retry the same request, or inspect refreshed history before unlocking a different request.'); await cases.reload();
    } finally { setBusy(''); }
  };
  const linkDefect = async () => {
    if (!defectKey.trim() || !evidenceId) return;
    setBusy('defect'); setError('');
    try { await api.linkDefect(id, projectId, { evidenceId, issueKey: defectKey.trim().toUpperCase(), testExecutionId: defectExecutionId || null }); setDefectKey(''); setDefectExecutionId(''); await defects.reload(); }
    catch (err) { setError(err?.status === 409 ? 'The requirement evidence changed. Latest defects were reloaded; review before trying again.' : 'The defect-link outcome may be unknown. Latest defects were reloaded; confirm whether it was linked before retrying.'); await defects.reload(); }
    finally { setBusy(''); }
  };
  return <div className="st-tr-grid">
    {error && <div className="st-wf-banner st-wf-banner--error" role="alert">{error}</div>}
    {canEdit && <section className="st-tr-section"><h3>Create test case</h3>
      <label className="st-wf-field">Title<input value={form.title} disabled={Boolean(uncertain.create)} onChange={(event) => setForm({ ...form, title: event.target.value })} maxLength={300}/></label>
      <label className="st-wf-field">Steps<textarea rows={3} value={form.steps} disabled={Boolean(uncertain.create)} onChange={(event) => setForm({ ...form, steps: event.target.value })} maxLength={8000}/></label>
      <label className="st-wf-field">Expected result<textarea rows={2} value={form.expectedResult} disabled={Boolean(uncertain.create)} onChange={(event) => setForm({ ...form, expectedResult: event.target.value })} maxLength={4000}/></label>
      <button type="button" className="st-wf-button st-wf-button--primary" onClick={create} disabled={Boolean(busy) || !form.title.trim() || !form.steps.trim() || !form.expectedResult.trim()}>{uncertain.create ? 'Retry same request' : 'Create test case'}</button>
      {uncertain.create && <button type="button" className="st-wf-button" onClick={() => { clearStableRequestId(pendingIds.current, uncertain.create.idempotency); setUncertain((current) => ({ ...current, create: null })); }}>I checked the refreshed list — start a new attempt</button>}
    </section>}
    <section className="st-tr-section"><h3>Test cases</h3><Resource resource={cases} emptyTitle="No test cases"><div className="st-tr-list">{cases.data.items.map((item) => <article className="st-tr-card" key={item.id}><div className="st-tr-card-head"><strong>{item.title}</strong><span>{item.state}</span></div><p>{item.steps}</p><small>Expected: {item.expectedResult}</small><small>Latest reported outcome: {item.lastResult || 'Not executed'}</small><button type="button" className="st-wf-button" onClick={() => setSelectedCase(item.id)}>View execution history</button>{canEdit && <button type="button" className="st-wf-button" onClick={() => setExecution((current) => ({ ...current, caseId: item.id }))} disabled={Boolean(uncertain.record)}>Record result</button>}</article>)}</div></Resource></section>
    {selectedCase && <section className="st-tr-section"><h3>Execution history</h3><Resource resource={executions} emptyTitle="No executions recorded"><div className="st-tr-list">{executions.data.items.map((item) => <article className="st-tr-card" key={item.id}><strong>{item.outcome}</strong><p>{item.observedResult}</p><small>{item.evidenceNote} · {showDate(item.at)}</small></article>)}</div></Resource></section>}
    {canEdit && execution.caseId && <section className="st-tr-section"><h3>Record test execution</h3><label className="st-wf-field">Outcome<select value={execution.outcome} disabled={Boolean(uncertain.record)} onChange={(event) => setExecution({ ...execution, outcome: event.target.value })}><option value="passed">Passed</option><option value="failed">Failed</option><option value="blocked">Blocked</option></select></label><label className="st-wf-field">Observed result<textarea value={execution.observedResult} disabled={Boolean(uncertain.record)} onChange={(event) => setExecution({ ...execution, observedResult: event.target.value })} rows={2}/></label><label className="st-wf-field">Evidence note<textarea value={execution.evidenceNote} disabled={Boolean(uncertain.record)} onChange={(event) => setExecution({ ...execution, evidenceNote: event.target.value })} rows={2}/></label><button type="button" className="st-wf-button st-wf-button--primary" onClick={record} disabled={Boolean(busy) || !execution.observedResult.trim() || !execution.evidenceNote.trim()}>{uncertain.record ? 'Retry same request' : 'Save execution'}</button>{uncertain.record && <button type="button" className="st-wf-button" onClick={() => { clearStableRequestId(pendingIds.current, uncertain.record.idempotency); setUncertain((current) => ({ ...current, record: null })); }}>I checked the refreshed history — start a new attempt</button>}<button type="button" className="st-wf-button" onClick={() => { if (!uncertain.record) setExecution({ caseId: '', outcome: 'passed', observedResult: '', evidenceNote: '' }); }} disabled={Boolean(uncertain.record)}>Cancel</button></section>}
    {canLinkDefect && <section className="st-tr-section"><h3>Link defect</h3><label className="st-wf-field">Jira defect key<input dir="ltr" value={defectKey} onChange={(event) => setDefectKey(event.target.value.toUpperCase())} placeholder="SYN-220"/></label><label className="st-wf-field">Related test execution (optional)<select value={defectExecutionId} onChange={(event) => setDefectExecutionId(event.target.value)}><option value="">No specific execution</option>{cases.data?.items?.map((item) => item.latestExecution?.id && <option key={item.latestExecution.id} value={item.latestExecution.id}>{item.title} · {item.lastResult}</option>)}</select></label><button type="button" className="st-wf-button" onClick={linkDefect} disabled={Boolean(busy) || !defectKey.trim()}>Link defect</button></section>}
    <section className="st-tr-section"><h3>Linked defects</h3><Resource resource={defects} emptyTitle="No defects linked"><div className="st-tr-list">{defects.data.items.map((item) => <article className="st-tr-card" key={item.id}><strong dir="ltr">{item.key}</strong><p>{item.summary}</p><small>{item.defectState || item.status} · Retest: {item.retest || 'Not reported'} · Latest outcome: {item.latestOutcome || 'Not reported'}</small>{item.url && <a href={item.url} target="_blank" rel="noreferrer">Open Jira defect</a>}</article>)}</div></Resource></section>
  </div>;
}

function CoverageTab({ id, projectId }) {
  const resource = useResource(() => api.getCoverage(id, projectId), [id, projectId]);
  if (resource.status === 'loading') return <LoadingState label="Loading coverage…"/>;
  if (resource.status === 'forbidden') return <ForbiddenState title="Coverage restricted" message="The backend did not authorize this evidence."/>;
  if (resource.status === 'error') return <ErrorState error={resource.error} onRetry={resource.reload}/>;
  if (!resource.data) return <EmptyState title="Coverage unavailable"/>;
  const { jira, github, testing } = resource.data;
  return <div className="st-tr-coverage">
    <section className="st-tr-section"><h3>Jira coverage · {jira.state}</h3><div className="st-tr-counts"><Count label="Linked work items" value={jira.linkedWorkItems}/><Count label="Done work items" value={jira.doneWorkItems}/><Count label="Open work items" value={jira.openWorkItems}/><Count label="Unknown work item status" value={jira.unknownWorkItemStatus}/><Count label="Unclassified issues" value={jira.unclassifiedIssues}/><Count label="Linked defects" value={jira.linkedDefects}/><Count label="Open defects" value={jira.openDefects}/><Count label="Closed in Jira" value={jira.closedInJiraDefects}/><Count label="Unknown defect status" value={jira.unknownDefectStatus}/></div></section>
    <section className="st-tr-section"><h3>GitHub evidence · {github.state}</h3>{(!github.canReadActivity || !github.canReadCode) && <div className="st-wf-banner">Partial evidence: one or more GitHub read capabilities are unavailable.</div>}<div className="st-tr-counts"><Count label="Confirmed commits" value={github.confirmedCommits}/><Count label="Confirmed pull requests" value={github.confirmedPullRequests}/><Count label="Confirmed files" value={github.confirmedFiles}/><Count label="Needs review" value={github.needsReviewLinks}/></div></section>
    <section className="st-tr-section"><h3>Testing coverage · {testing.state}</h3><div className="st-tr-counts"><Count label="Current test cases" value={testing.currentCases}/><Count label="Prior revision cases" value={testing.priorRevisionCases}/><Count label="Executed cases" value={testing.executedCases}/><Count label="Reported passed" value={testing.reportedPassed}/><Count label="Reported failed" value={testing.reportedFailed}/><Count label="Blocked" value={testing.blocked}/><Count label="Not executed" value={testing.notExecuted}/><Count label="Unknown outcome" value={testing.unknownOutcome}/></div><p>Execution coverage: {percent(testing.executionCoveragePercent)} · Reported pass coverage: {percent(testing.reportedPassCoveragePercent)}</p><small>Coverage values are supplied by the backend; Jira status alone does not determine delivery.</small></section>
  </div>;
}

function ImpactTab({ id, projectId }) {
  const resource = useResource(() => api.getImpact(id, projectId), [id, projectId]);
  if (resource.status === 'loading') return <LoadingState label="Analyzing change impact…"/>;
  if (resource.status === 'forbidden') return <ForbiddenState title="Impact analysis restricted" message="The backend did not authorize this project evidence."/>;
  if (resource.status === 'error') return <ErrorState error={resource.error} onRetry={resource.reload}/>;
  if (!resource.data) return <EmptyState title="Impact analysis unavailable"/>;
  const data = resource.data;
  return <div className="st-tr-grid"><div className="st-wf-banner">Backend impact state: <strong>{data.state}</strong></div>
    <section className="st-tr-section"><h3>Requirement change</h3><p>Previous source version: {display(data.change.previousSourceVersion)}</p><p>Text changed: {display(data.change.textChanged)} · Quote changed: {display(data.change.quoteChanged)}</p><div><strong>Previous</strong><p dir="auto">{data.change.previousRequirement || 'No previous version'}</p><strong>Current</strong><p dir="auto">{data.change.currentRequirement}</p></div></section>
    {['jira', 'github', 'testing'].map((key) => <section className="st-tr-section" key={key}><h3>{key.toUpperCase()} · {data[key].state || 'Not reported'}</h3><div className="st-tr-list">{data[key].items.map((item, index) => <article className="st-tr-card" key={index}><strong dir="auto">{item.key || item.repository || item.title || item.entityId}</strong><p>{item.summary || item.reason || item.latestOutcome}</p></article>)}</div></section>)}
  </div>;
}

function DeliveryTab({ id, projectId, canDecide }) {
  const resource = useResource(() => api.getDelivery(id, projectId), [id, projectId]);
  const [decision, setDecision] = useState('accepted');
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [uncertain, setUncertain] = useState(null);
  const pendingIds = useRef(new Map());
  if (resource.status === 'loading') return <LoadingState label="Loading delivery assessment…"/>;
  if (resource.status === 'forbidden') return <ForbiddenState title="Delivery assessment restricted" message="The backend did not authorize this project evidence."/>;
  if (resource.status === 'error') return <ErrorState error={resource.error} onRetry={resource.reload}/>;
  if (!resource.data) return <EmptyState title="Delivery assessment unavailable"/>;
  const data = resource.data;
  const decide = async () => {
    const currentPayload = {
      evidenceId: data.evidenceId,
      decisionId: data.latestDecision?.id || null,
      decision,
      fingerprint: data.fingerprint,
      note: note.trim(),
    };
    const payload = uncertain?.payload || currentPayload;
    if (!payload.note.trim() || !payload.fingerprint) return;
    const idempotency = uncertain?.idempotency || getStableRequestId(pendingIds.current, 'delivery-decision', payload, api.createRequestId);
    setBusy(true); setMessage('');
    try {
      await api.submitDecision(id, projectId, { ...payload, requestId: idempotency.requestId });
      clearStableRequestId(pendingIds.current, idempotency);
      setUncertain(null);
      setNote(''); setMessage('Decision recorded against the current evidence fingerprint.'); await resource.reload();
    } catch (error) {
      if (error?.status === 409) {
        clearStableRequestId(pendingIds.current, idempotency);
        setUncertain(null);
      } else setUncertain({ idempotency, payload });
      setMessage(error?.status === 409 ? 'The evidence changed (409). The latest assessment was reloaded; review it before making a new decision.' : 'The result may be unknown. Retry the same decision, or inspect the refreshed assessment before unlocking a different decision.');
      await resource.reload();
    } finally { setBusy(false); }
  };
  return <div className="st-tr-grid"><section className="st-tr-section"><h3>Delivery assessment · {data.status}</h3><p>Verification type: {data.verificationType || 'Not reported'}</p><p>Evidence fingerprint: <code>{data.fingerprint || 'Unavailable'}</code></p>
    {data.reasons.length > 0 && <><strong>Backend blockers</strong><ul>{data.reasons.map((reason, index) => <li key={index}>{reason}</li>)}</ul></>}
    {data.latestDecision && <div className="st-tr-card"><strong>Latest decision: {data.latestDecision.decision}</strong><p>{data.latestDecision.note}</p><small>{data.latestDecision.reviewer} · {showDate(data.latestDecision.reviewedAt)} · evidence v{data.latestDecision.sourceVersion}</small></div>}
  </section>
  {canDecide && <section className="st-tr-section"><h3>Record delivery review decision</h3><label className="st-wf-field">Decision<select value={decision} disabled={Boolean(uncertain)} onChange={(event) => setDecision(event.target.value)}><option value="accepted">Accept</option><option value="withdrawn">Withdraw prior decision</option></select></label><label className="st-wf-field">Decision note<textarea rows={3} value={note} disabled={Boolean(uncertain)} onChange={(event) => setNote(event.target.value)} maxLength={4000}/></label><button type="button" className="st-wf-button st-wf-button--primary" onClick={decide} disabled={busy || (!uncertain && (!note.trim() || !data.fingerprint))}>{busy ? 'Saving…' : uncertain ? 'Retry same decision' : 'Record decision'}</button>{uncertain && <button type="button" className="st-wf-button" onClick={() => { clearStableRequestId(pendingIds.current, uncertain.idempotency); setUncertain(null); }}>I checked the refreshed assessment — start a new decision</button>}{message && <div className="st-wf-banner" role="status">{message}</div>}</section>}
  </div>;
}

function GraphTab({ id, projectId }) {
  const [section, setSection] = useState('all');
  const [offset, setOffset] = useState(0);
  const [graphRevision, setGraphRevision] = useState('');
  const resource = useResource(() => api.getGraph(id, projectId, {
    section, offset, limit: 30, depth: 2, expectedGraphRevision: offset > 0 ? graphRevision : '',
  }), [id, projectId, section, offset, offset > 0 ? graphRevision : '']);
  useEffect(() => { if (resource.data?.graphRevision) setGraphRevision(resource.data.graphRevision); }, [resource.data?.graphRevision]);
  const [selected, setSelected] = useState('');
  if (resource.status === 'loading') return <LoadingState label="Loading traceability graph…"/>;
  if (resource.status === 'forbidden') return <ForbiddenState title="Graph restricted" message="Only authorized evidence is returned by the backend."/>;
  if (resource.status === 'error') return resource.error?.status === 409
    ? <div className="st-wf-banner st-wf-banner--error">The graph changed while loading another page. <button type="button" onClick={() => { setOffset(0); setGraphRevision(''); }}>Reload graph</button></div>
    : <ErrorState error={resource.error} onRetry={resource.reload}/>;
  if (!resource.data) return <EmptyState title="Graph unavailable"/>;
  const layout = layoutGraph({ nodes: resource.data.nodes, edges: resource.data.edges });
  const node = resource.data.nodes.find((item) => item.id === selected);
  const sectionInfo = resource.data.sections.find((item) => item.section === section);
  return <div className="st-tr-grid"><div className="st-wf-row"><label className="st-wf-field">Graph section<select value={section} onChange={(event) => { setSection(event.target.value); setOffset(0); setGraphRevision(''); setSelected(''); }}><option value="all">All evidence</option><option value="versions">Version history</option><option value="jira">Jira</option><option value="github">GitHub</option><option value="testing">Testing</option><option value="defects">Defects</option><option value="delivery">Delivery</option><option value="hierarchy">Jira hierarchy</option></select></label><small>Graph revision: {resource.data.graphRevision || '—'} · Source version: {resource.data.sourceVersion}</small></div>
    {layout.nodes.length === 0 ? <EmptyState title="No graph nodes"/> : <div className="st-tr-graph-canvas" style={{ minHeight: layout.graphHeight }}><svg viewBox={`0 0 ${layout.width} ${layout.graphHeight}`} role="img" aria-label="Interactive requirement traceability graph">
      {layout.edges.map((edge) => <line key={edge.id} x1={edge.x1} y1={edge.y1} x2={edge.x2} y2={edge.y2} className="st-tr-graph-edge"/>)}
      {layout.nodes.map((item) => <g key={item.id} className={`st-tr-graph-node ${selected === item.id ? 'is-selected' : ''}`} onClick={() => setSelected(item.id)} role="button" tabIndex="0" onKeyDown={(event) => { if (event.key === 'Enter' || event.key === ' ') setSelected(item.id); }}>
        <rect x={item.x} y={item.y} width={item.width} height={item.height} rx="8"/><text x={item.x + 12} y={item.y + 24}>{item.title.slice(0, 30)}</text><text x={item.x + 12} y={item.y + 43} className="st-tr-graph-type">{item.type}</text>
      </g>)}
    </svg></div>}
    {node && <section className="st-tr-section"><h3>{node.title}</h3><p>{node.type}</p>{node.description && <p dir="auto">{node.description}</p>}{node.url && <a href={node.url} target="_blank" rel="noreferrer">Open authorized source</a>}{Object.entries(node.data || {}).filter(([, value]) => ['string', 'number', 'boolean'].includes(typeof value)).slice(0, 8).map(([key, value]) => <small key={key}>{key}: {String(value)}</small>)}</section>}
     {section !== 'all' && section !== 'hierarchy' && sectionInfo?.nextOffset != null && <button type="button" className="st-wf-button" onClick={() => setOffset(sectionInfo.nextOffset)}>Load more graph evidence</button>}
  </div>;
}

function Detail({ id, projectId, perms, onBack }) {
  const [tab, setTab] = useState('overview');
  const detail = useResource(() => api.getRequirement(id, projectId), [id, projectId]);
  if (detail.status === 'loading') return <LoadingState label="Loading requirement…"/>;
  if (detail.status === 'forbidden') return <ForbiddenState title="Requirement restricted" message="The backend did not authorize this requirement in the selected project."/>;
  if (detail.status === 'error') return <ErrorState error={detail.error} onRetry={detail.reload}/>;
  if (!detail.data) return <EmptyState title="Requirement unavailable"/>;
  const requirement = detail.data;
  const tabs = ['overview', 'history', 'jira', 'github', 'tests', 'coverage', 'impact', 'delivery', 'graph'];
  return <div className="st-tr-detail">
    <button type="button" className="st-wf-button" onClick={onBack}>← Back to catalog</button>
    <header className="st-tr-detail-head"><span className="st-tr-key">{requirement.stableKey}</span><h2 dir="auto">{requirement.title}</h2><p>{requirement.sourceTitle} · {requirement.sourceKind} · source version {requirement.sourceVersion}</p><blockquote dir="auto">{requirement.description}</blockquote><small>Evidence ID: {requirement.evidenceId} · Approved {showDate(requirement.approvedAt)}</small></header>
    <nav className="st-tr-tabs" aria-label="Requirement traceability sections">{tabs.map((value) => <button type="button" key={value} className={tab === value ? 'is-active' : ''} onClick={() => setTab(value)}>{value === 'github' ? 'GitHub' : value[0].toUpperCase() + value.slice(1)}</button>)}</nav>
    {tab === 'overview' && <section className="st-tr-section"><h3>Approved requirement</h3><p dir="auto">{requirement.title}</p><p dir="auto">{requirement.description}</p><div className="st-tr-counts"><Count label="Source version" value={requirement.sourceVersion}/><Count label="Source kind" value={requirement.sourceKind}/><Count label="Approved by" value={requirement.approvedBy}/></div></section>}
    {tab === 'history' && <HistoryTab id={id} projectId={projectId}/>}
    {tab === 'jira' && <JiraTab id={id} projectId={projectId} evidenceId={requirement.evidenceId} canEdit={perms.canEdit && perms.canReadJira}/>}
    {tab === 'github' && <GitHubTab id={id} projectId={projectId} evidenceId={requirement.evidenceId} canEdit={perms.canEdit && perms.canReadGitHub}/>}
    {tab === 'tests' && <TestsTab id={id} projectId={projectId} evidenceId={requirement.evidenceId} canEdit={perms.canEdit} canLinkDefect={perms.canEdit && perms.canReadJira}/>}
    {tab === 'coverage' && <CoverageTab id={id} projectId={projectId}/>}
    {tab === 'impact' && <ImpactTab id={id} projectId={projectId}/>}
    {tab === 'delivery' && <DeliveryTab id={id} projectId={projectId} canDecide={perms.canDecide}/>}
    {tab === 'graph' && <GraphTab id={id} projectId={projectId}/>}
  </div>;
}

export default function TraceabilityPage({ permissions = {}, projects = [] }) {
  const [mode, setMode] = useState('catalog');
  const [openId, setOpenId] = useState('');
  const firstProjectId = String(projectIdOf(projects[0] || ''));
  const [filters, setFilters] = useState({ q: '', page: 1, projectId: firstProjectId });
  useEffect(() => {
    if (!filters.projectId && firstProjectId) setFilters((current) => ({ ...current, projectId: firstProjectId, page: 1 }));
  }, [filters.projectId, firstProjectId]);
  const perms = useMemo(() => ({
    canEdit: Boolean(permissions.canEdit),
    canDecide: Boolean(permissions.canDecide),
    canReadJira: Boolean(permissions.canReadJira),
    canReadGitHub: Boolean(permissions.canReadGitHub),
  }), [permissions.canEdit, permissions.canDecide]);
  const list = useResource(() => filters.projectId
    ? api.listRequirements({ q: filters.q, projectId: filters.projectId, page: filters.page })
    : Promise.resolve({ items: [], total: 0, pageSize: 30, page: 1 }), [filters.projectId, filters.q, filters.page]);
  return <div className="st-tr st-view-enter">
    <header className="st-tr-head"><span className="st-eyebrow">PROJECT KNOWLEDGE</span><h1>Requirements Traceability</h1><p>Evidence-backed requirement history, Jira links, GitHub proof, tests, defects, delivery decisions and graph relationships. Metrics and states are read from the backend.</p></header>
    <div className="st-wf-row"><label className="st-wf-field">Project<select value={filters.projectId} onChange={(event) => { setFilters({ ...filters, projectId: event.target.value, page: 1 }); setOpenId(''); }}><option value="">Select project…</option>{projects.map((project) => <option key={projectIdOf(project)} value={projectIdOf(project)}>{projectNameOf(project)}</option>)}</select></label>
      {!openId && <div className="st-tr-mode"><button type="button" className={mode === 'catalog' ? 'is-active' : ''} onClick={() => setMode('catalog')}>Approved catalog</button><button type="button" className={mode === 'matrix' ? 'is-active' : ''} onClick={() => setMode('matrix')}>Traceability matrix</button></div>}</div>
    {!filters.projectId ? <EmptyState title="Select a project" description="Traceability is scoped to a project. Choose one to load its approved requirements."/>
      : openId ? <Detail id={openId} projectId={filters.projectId} perms={perms} onBack={() => setOpenId('')}/>
        : mode === 'matrix' ? <Matrix projectId={filters.projectId} onOpen={(id) => setOpenId(id)}/>
          : <section className="st-tr-grid"><label className="st-wf-field">Search requirements<input type="search" value={filters.q} onChange={(event) => setFilters({ ...filters, q: event.target.value, page: 1 })} placeholder="Requirement text or stable identity"/></label>
            <Resource resource={list} emptyTitle="No approved requirements" emptyDescription="Approved requirements will appear here when the backend has indexed them.">
              <div className="st-tr-list">{list.data.items.map((item) => <button type="button" className="st-tr-row" key={item.id} onClick={() => setOpenId(item.id)}><span className="st-tr-key">{item.stableKey}</span><strong dir="auto">{item.title}</strong><small>{item.sourceTitle} · {item.sourceKind} · v{item.sourceVersion}</small><span className="st-tr-row-arrow">View traceability →</span></button>)}</div>
              <Pager page={list.data.page} pageSize={list.data.pageSize} total={list.data.total} onPage={(page) => setFilters({ ...filters, page })}/>
            </Resource>
          </section>}
  </div>;
}
