import { useCallback, useEffect, useRef, useState } from 'react';
import ExecutionLedger from '../shared/ExecutionLedger.jsx';
import { canComplete } from '../shared/executionModel.js';
import { EmptyState, ErrorState, ForbiddenState, LoadingState } from '../../components/common/StateViews.jsx';
import { classifyError, errorMessage, isSilentError } from '../../lib/errors.js';
import { sessionScope } from '../../lib/sessionScope.js';
import { reauthorizeJiraWriteScope } from '../../services/workspaceService.js';
import { vetAuthorizationUrl } from '../../lib/oauth.js';
import { JIRA_WRITE_EXECUTION_ENABLED } from './jiraWriteContract.js';
import {
  confirmJiraWritePreview, createJiraWritePreview, executeJiraWriteStep, getJiraWriteExecution, getJiraWritePreview, listJiraWriteLedger,
  listJiraWritePreviews, prepareJiraWriteExecution, recoverJiraWriteStep, reviseJiraWritePreview, stageJiraWriteExecution,
} from './jiraWriteService.js';
import '../shared/workflow.css';

const SESSION_KEY = 'st-jw-active'; // only an opaque id, never content: lets a refresh restore the in-progress preview/execution

const TYPE_LABEL = { create: 'Create', edit: 'Edit', assign: 'Assign', comment: 'Comment', transition: 'Transition', delete: 'Delete', bulk: 'Bulk' };

export default function JiraWritePage() {
  const [view, setView] = useState({ status: 'loading', error: null });
  const [preview, setPreview] = useState(null);
  const [execution, setExecution] = useState(null);
  const [recent, setRecent] = useState([]);
  const [ledger, setLedger] = useState([]);
  const [instruction, setInstruction] = useState('');
  const [projectKey, setProjectKey] = useState('');
  const [phrase, setPhrase] = useState('');
  const [consent, setConsent] = useState(false);
  const [busy, setBusy] = useState('');
  const [busyStep, setBusyStep] = useState(null);
  const [message, setMessage] = useState({ kind: '', text: '' });
  const alive = useRef(true);
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);

  const clearAll = useCallback(() => { setPreview(null); setExecution(null); setRecent([]); setLedger([]); setInstruction(''); setPhrase(''); setConsent(false); try { sessionStorage.removeItem(SESSION_KEY); } catch { /* ignore */ } }, []);
  useEffect(() => sessionScope.registerCache(clearAll), [clearAll]);

  const say = (kind, text) => setMessage({ kind, text });
  const failWith = useCallback((error, fallback) => { if (!isSilentError(error)) say('error', errorMessage(error, fallback)); }, []);
  const remember = (value) => { try { if (value) sessionStorage.setItem(SESSION_KEY, JSON.stringify(value)); else sessionStorage.removeItem(SESSION_KEY); } catch { /* storage unavailable */ } };

  // Restore after a browser refresh: execution first (it supersedes the preview), then the preview, then the list.
  useEffect(() => {
    (async () => {
      try {
        let saved = null;
        try { saved = JSON.parse(sessionStorage.getItem(SESSION_KEY) || 'null'); } catch { saved = null; }
        const [previews, history] = await Promise.all([listJiraWritePreviews(), listJiraWriteLedger().catch(() => [])]);
        if (!alive.current) return;
        setRecent(previews); setLedger(history);
        if (saved?.executionId) setExecution(await getJiraWriteExecution(saved.executionId).catch(() => null));
        else if (saved?.previewId) setPreview(await getJiraWritePreview(saved.previewId).catch(() => null));
        setView({ status: 'ready', error: null });
      } catch (error) {
        if (isSilentError(error)) return;
        setView({ status: classifyError(error) === 'forbidden' ? 'forbidden' : 'error', error });
      }
    })();
  }, []);

  const reloadPreview = useCallback(async (id) => { const next = await getJiraWritePreview(id); if (alive.current) setPreview(next); return next; }, []);
  const reloadExecution = useCallback(async (id) => { const next = await getJiraWriteExecution(id); if (alive.current) setExecution(next); return next; }, []);
  const onConflict = async (error, reload) => {
    if (classifyError(error) !== 'conflict') return false;
    try { await reload(); } catch { /* shown below */ }
    say('error', 'This item changed on the server (stale revision). It was reloaded; review it and confirm again. Nothing was retried.');
    return true;
  };

  const generate = async () => {
    if (!instruction.trim()) return;
    setBusy('preview'); say('', '');
    try { const next = await createJiraWritePreview({ instruction: instruction.trim(), projectKey: projectKey.trim().toUpperCase() }); setPreview(next); setExecution(null); setConsent(false); setPhrase(''); remember({ previewId: next.id }); }
    catch (error) { failWith(error, 'The preview could not be generated.'); }
    finally { setBusy(''); }
  };

  const revise = async () => {
    if (!preview || !instruction.trim()) return;
    setBusy('revise'); say('', '');
    try { const next = await reviseJiraWritePreview(preview.id, { revision: preview.revision, instruction: instruction.trim() }); setPreview(next); setConsent(false); setPhrase(''); }
    catch (error) { if (!(await onConflict(error, () => reloadPreview(preview.id)))) failWith(error, 'The preview could not be revised.'); }
    finally { setBusy(''); }
  };

  const expectedPhrase = preview ? (preview.destructive ? `DELETE ${preview.operations.length}` : `CONFIRM ${preview.operations.length}`) : '';
  const confirmReady = Boolean(preview) && preview.blockers.length === 0 && !preview.expired && consent && (!preview.elevated || phrase.trim().toUpperCase() === expectedPhrase);

  const confirm = async () => {
    if (!confirmReady) return;
    setBusy('confirm'); say('', '');
    try {
      const confirmed = await confirmJiraWritePreview(preview.id, { revision: preview.revision, elevatedPhrase: preview.elevated ? phrase.trim() : '' });
      setPreview(confirmed);
      const staged = await prepareJiraWriteExecution(confirmed.id, { revision: confirmed.revision });
      const saved = staged?.requestId ? await stageJiraWriteExecution(staged.requestId, { revision: confirmed.revision, payloadFingerprint: staged.payloadFingerprint }) : staged;
      setExecution(saved); remember({ executionId: saved?.requestId, previewId: confirmed.id });
      say('info', 'Confirmed and staged. Confirmation is consent, not execution: no Jira change has been made.');
    } catch (error) { if (!(await onConflict(error, () => reloadPreview(preview.id)))) failWith(error, 'The preview could not be confirmed.'); }
    finally { setBusy(''); }
  };

  const executionId = execution?.requestId;
  const runStep = async (step, kind) => {
    if (!executionId) return;
    setBusyStep(step.index); say('', '');
    const body = { requestId: execution.requestId, payloadFingerprint: execution.payloadFingerprint, ...(kind === 'rearm' ? { rearm: true } : {}) };
    try { if (kind === 'recover') await recoverJiraWriteStep(executionId, step.index, body); else await executeJiraWriteStep(executionId, step.index, body); await reloadExecution(executionId); }
    catch (error) {
      if (!(await onConflict(error, () => reloadExecution(executionId)))) { failWith(error, 'The step outcome is not confirmed. The ledger was reloaded; reconcile it if marked unknown.'); await reloadExecution(executionId).catch(() => {}); }
    } finally { setBusyStep(null); }
  };

  const reauthorize = async () => {
    try { window.location.assign(vetAuthorizationUrl(await reauthorizeJiraWriteScope(), 'Jira')); }
    catch (error) { failWith(error, 'Jira write authorization could not be started.'); }
  };

  const reset = () => { setPreview(null); setExecution(null); setInstruction(''); setConsent(false); setPhrase(''); say('', ''); remember(null); listJiraWritePreviews().then((items) => alive.current && setRecent(items)).catch(() => {}); };

  if (view.status === 'loading') return <div className="st-jw"><LoadingState label="Loading Jira Write…"/></div>;
  if (view.status === 'forbidden') return <div className="st-jw"><ForbiddenState title="Jira Write restricted" message="Your account is not allowed to use the Jira Write agent."/></div>;
  if (view.status === 'error') return <div className="st-jw"><ErrorState error={view.error} onRetry={() => window.location.reload()}/></div>;

  return (
    <div className="st-jw st-view-enter">
      <header className="st-jw__head"><span className="st-eyebrow">JARVIS · WRITE MODE</span><h1>Jira Write</h1>
        <p>Describe a change, review the exact preview, confirm it, then send each step to Jira explicitly. Jarvis never changes Jira directly, and confirmation never bypasses review.</p></header>
      {!JIRA_WRITE_EXECUTION_ENABLED && <div className="st-wf-banner st-wf-banner--locked" role="status"><strong>Execution is disabled</strong><span>You can preview, confirm and stage changes. Sending to Jira stays off until the backend security release approval.</span></div>}
      <div className="st-wf-row"><button type="button" className="st-wf-button" onClick={reauthorize}>Re-authorize Jira write access</button><small>Use this if Jira reports missing write scope or an expired/revoked connection.</small></div>
      {message.text && <div className={`st-wf-banner ${message.kind === 'error' ? 'st-wf-banner--error' : ''}`} role={message.kind === 'error' ? 'alert' : 'status'}>{message.text}</div>}

      {!execution && (
        <section className="st-wf-section" aria-label="Instruction">
          <h3>{preview ? 'Revise the instruction' : '1 · Instruction'}</h3>
          <label className="st-wf-field">What should change in Jira?<textarea dir="auto" rows={3} maxLength={4000} value={instruction} onChange={(event) => setInstruction(event.target.value)} placeholder="e.g. Create a story “Checkout retry” with 3 subtasks and assign the first to Sara"/></label>
          <label className="st-wf-field">Project key (optional)<input type="text" dir="ltr" maxLength={20} value={projectKey} onChange={(event) => setProjectKey(event.target.value)} placeholder="ERP"/></label>
          <div className="st-wf-row"><button type="button" className="st-wf-button st-wf-button--primary" onClick={preview ? revise : generate} disabled={!instruction.trim() || Boolean(busy)}>{busy === 'preview' || busy === 'revise' ? 'Generating preview…' : preview ? 'Revise preview' : 'Generate preview'}</button>
            {preview && <button type="button" className="st-wf-button" onClick={reset}>Discard</button>}</div>
        </section>
      )}

      {preview && !execution && (
        <section className="st-wf-section" aria-label="Preview">
          <h3>2 · Preview <small>revision {preview.revision || '—'}</small></h3>
          {preview.expired && <div className="st-wf-banner st-wf-banner--error" role="alert">This preview is stale. Revise it to regenerate against live Jira data.</div>}
          <ol className="st-jw__ops">{preview.operations.map((op) => (
            <li key={op.id}><span className={`st-ledger__badge ${op.type === 'delete' ? 'is-rejected' : ''}`}>{TYPE_LABEL[op.type] || op.type}</span>
              <div dir="auto"><strong>{op.issueKey || op.issueType || 'New issue'}{op.summary ? ` · ${op.summary}` : ''}</strong>
                {op.assignee.accountId && <small>Assignee: {op.assignee.name || op.assignee.accountId} {op.assignee.verified ? '(verified Jira account)' : '(NOT verified)'}</small>}
                {op.transition.name && <small>Transition: {op.transition.name}</small>}{op.comment && <small>Comment: {op.comment}</small>}
                {op.blockers.map((blocker) => <small key={blocker} className="st-ledger__error">{blocker}</small>)}</div></li>))}</ol>
          {preview.blockers.length > 0 && <ul className="st-wf-blockers">{preview.blockers.map((blocker) => <li key={blocker} dir="auto">{blocker}</li>)}</ul>}
          <label className="st-wf-confirm"><input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)} disabled={preview.blockers.length > 0}/><span>I reviewed this exact preview (revision {preview.revision || '—'}). I understand confirming does not execute it.</span></label>
          {preview.elevated && <label className="st-wf-field"><span>{preview.destructive ? 'Destructive operation.' : 'Bulk operation.'} Type <b dir="ltr">{expectedPhrase}</b> to confirm</span><input type="text" dir="ltr" value={phrase} onChange={(event) => setPhrase(event.target.value)} autoComplete="off" spellCheck="false"/></label>}
          <div className="st-wf-row"><button type="button" className={`st-wf-button ${preview.destructive ? 'st-wf-button--danger' : 'st-wf-button--primary'}`} onClick={confirm} disabled={!confirmReady || Boolean(busy)}>{busy === 'confirm' ? 'Confirming…' : 'Confirm and stage'}</button></div>
        </section>
      )}

      {execution && (
        <section aria-label="Execution">
          <h3>3 · Execution ledger</h3>
          {execution.redacted ? <EmptyState title="Redacted" message="The server redacted the content of this historical execution."/> : (
            <ExecutionLedger publication={execution} busyStep={busyStep} executionEnabled={JIRA_WRITE_EXECUTION_ENABLED}
              onExecute={(step, rearm) => runStep(step, rearm ? 'rearm' : 'execute')} onRecover={(step) => runStep(step, 'recover')}/>)}
          <div className="st-wf-row"><button type="button" className="st-wf-button" onClick={() => reloadExecution(executionId)} disabled={busyStep !== null}>Refresh status</button>
            {(execution.completed || canComplete(execution)) && <button type="button" className="st-wf-button" onClick={reset}>Start a new request</button>}</div>
        </section>
      )}

      {!preview && !execution && (recent.length > 0 || ledger.length > 0) && (
        <section className="st-wf-section"><h3>Recent</h3>
          <ul className="st-jw__recent">{recent.map((item) => <li key={item.id}><button type="button" className="st-wf-button" onClick={() => { setPreview(item); remember({ previewId: item.id }); }} dir="auto">{item.instruction.slice(0, 80) || item.id} · {item.status}</button></li>)}
            {ledger.map((item) => <li key={item.id}><button type="button" className="st-wf-button" onClick={() => reloadExecution(item.id).then(() => remember({ executionId: item.id }))}>{item.redacted ? 'Redacted execution' : (item.summary || item.id)} · {item.status}</button></li>)}</ul></section>
      )}
    </div>
  );
}
