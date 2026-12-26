import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { EmptyState, ErrorState, ForbiddenState, LoadingState } from '../../components/common/StateViews.jsx';
import { classifyError, errorMessage, isSilentError } from '../../lib/errors.js';
import { sessionScope } from '../../lib/sessionScope.js';
import { reauthorizeJiraWriteScope } from '../../services/workspaceService.js';
import { vetAuthorizationUrl } from '../../lib/oauth.js';
import {
  confirmJiraWritePreview, createJiraWritePreview, discardJiraWritePreview,
  executeJiraWriteStep, getJiraWriteExecution, getJiraWritePreview,
  prepareJiraWriteExecution, recoverJiraWriteStep, resolveJiraWriteMetadata,
  reviseJiraWritePreview, stageJiraWriteExecution,
} from './jiraWriteService.js';
import ExecutionLedger from '../shared/ExecutionLedger.jsx';
import '../shared/workflow.css';
import './jiraWrite.css';

const SESSION_KEY = 'st-jw-active-preview';
const projectIdOf = (project) => String(project?.projectId ?? project?.ProjectId ?? project?.id ?? project?.Id ?? '');
const projectNameOf = (project) => String(project?.projectName ?? project?.ProjectName ?? project?.name ?? project?.Name ?? projectIdOf(project));
const newAction = (operation = 'create') => ({ operation, issueKey: '' });

function safeSessionPreviewId() {
  try {
    const value = JSON.parse(sessionStorage.getItem(SESSION_KEY) || 'null');
    return typeof value?.previewId === 'string' ? value.previewId : '';
  } catch { return ''; }
}

export default function JiraWritePage({ projects = [], permissions = {}, canReauthorize = false }) {
  const [view, setView] = useState({ status: 'loading', error: null });
  const [preview, setPreview] = useState(null);
  const [metadata, setMetadata] = useState(null);
  const [choices, setChoices] = useState({});
  const [execution, setExecution] = useState(null);
  const [projectId, setProjectId] = useState(projectIdOf(projects[0] || {}));
  const [instruction, setInstruction] = useState('');
  const [actions, setActions] = useState([newAction()]);
  const allowedOperations = useMemo(() => [
    permissions.canCreateIssues && 'create',
    permissions.canEditIssues && 'edit',
    permissions.canAssignIssues && 'assign',
    permissions.canAddComments && 'comment',
    permissions.canTransitionIssues && 'transition',
    permissions.canDeleteIssues && 'delete',
  ].filter(Boolean), [permissions.canCreateIssues, permissions.canEditIssues, permissions.canAssignIssues, permissions.canAddComments, permissions.canTransitionIssues, permissions.canDeleteIssues]);
  const canBulk = Boolean(permissions.canBulkOperations);
  useEffect(() => {
    if (!allowedOperations.length) return;
    setActions((current) => current.map((action) => allowedOperations.includes(action.operation) ? action : { ...action, operation: allowedOperations[0], issueKey: '' }));
  }, [allowedOperations]);
  const [consent, setConsent] = useState(false);
  const [explicitText, setExplicitText] = useState('');
  const [busy, setBusy] = useState('');
  const [busyStep, setBusyStep] = useState(null);
  const [message, setMessage] = useState({ kind: '', text: '' });
  const alive = useRef(true);

  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  useEffect(() => {
    if (!projectId && projects.length) setProjectId(projectIdOf(projects[0]));
  }, [projects, projectId]);

  const clearAll = useCallback(() => {
    setPreview(null); setMetadata(null); setChoices({}); setExecution(null);
    setInstruction(''); setConsent(false); setExplicitText('');
    try { sessionStorage.removeItem(SESSION_KEY); } catch { /* storage unavailable */ }
  }, []);
  useEffect(() => sessionScope.registerCache(clearAll), [clearAll]);

  const say = (kind, text) => setMessage({ kind, text });
  const failWith = useCallback((error, fallback) => {
    if (!isSilentError(error)) say('error', errorMessage(error, fallback));
  }, []);

  const reloadPreview = useCallback(async (id) => {
    const next = await getJiraWritePreview(id);
    if (alive.current) setPreview(next);
    return next;
  }, []);
  const reloadExecution = useCallback(async (id) => {
    const next = await getJiraWriteExecution(id);
    if (alive.current) setExecution(next);
    return next;
  }, []);

  useEffect(() => {
    let active = true;
    (async () => {
      try {
        const id = safeSessionPreviewId();
        if (id) {
          const restored = await getJiraWritePreview(id);
          if (!active) return;
          setPreview(restored);
          if (restored.status === 'confirmed') {
            const ledger = await getJiraWriteExecution(id).catch(() => null);
            if (active) setExecution(ledger);
          } else {
            const observed = await resolveJiraWriteMetadata(id, { expectedRevision: restored.revision, choices: [] }).catch(() => null);
            if (active && observed) setMetadata(observed);
          }
        }
        if (active) setView({ status: 'ready', error: null });
      } catch (error) {
        if (!active || isSilentError(error)) return;
        setView({ status: classifyError(error) === 'forbidden' ? 'forbidden' : 'error', error });
      }
    })();
    return () => { active = false; };
  }, []);

  const onConflict = async (error, previewId = preview?.id) => {
    if (classifyError(error) !== 'conflict') return false;
    if (previewId) {
      try {
        const latest = await reloadPreview(previewId);
        setMetadata(null); setChoices({}); setConsent(false); setExplicitText('');
        if (latest?.status === 'confirmed') await reloadExecution(previewId).catch(() => {});
      } catch { /* the visible error below remains authoritative */ }
    }
    say('error', 'The server state changed (409). Latest data was reloaded; review it and prepare again. Nothing was retried.');
    return true;
  };

  const changeAction = (index, patch) => setActions((current) => current.map((action, i) => i === index ? { ...action, ...patch } : action));
  const updateChoice = (index, patch) => {
    setChoices((current) => ({ ...current, [index]: { ...(current[index] || {}), ...patch } }));
    setMetadata((current) => current ? { ...current, reviewToken: '', confirmationAvailable: false } : current);
    setConsent(false);
    setExplicitText('');
  };

  const generate = async () => {
    if (!projectId || !instruction.trim() || !actions.length || actions.some((a) => a.operation !== 'create' && !a.issueKey.trim()) || !actions.every((a) => allowedOperations.includes(a.operation)) || (actions.length > 1 && !canBulk)) return;
    setBusy('preview'); say('', '');
    try {
      const body = {
        projectId,
        instruction: instruction.trim(),
        actions: actions.map((action) => ({ operation: action.operation, ...(action.issueKey.trim() ? { issueKey: action.issueKey.trim().toUpperCase() } : {}) })),
      };
      const next = await createJiraWritePreview(body);
      if (!alive.current) return;
      setPreview(next?.id ? next : null); setExecution(null); setMetadata(null); setChoices({});
      setConsent(false); setExplicitText('');
      if (!next?.id) { say('info', next?.question || 'The assistant needs more detail. Update the instruction and try again.'); return; }
      if (next?.id) {
        try { sessionStorage.setItem(SESSION_KEY, JSON.stringify({ previewId: next.id })); } catch { /* storage unavailable */ }
      }
    } catch (error) { failWith(error, 'The preview could not be generated.'); }
    finally { setBusy(''); }
  };

  const revise = async () => {
    if (!preview || !instruction.trim()) return;
    setBusy('revise'); say('', '');
    try {
      const next = await reviseJiraWritePreview(preview.id, { expectedRevision: preview.revision, instruction: instruction.trim() });
      setPreview(next); setMetadata(null); setChoices({}); setConsent(false); setExplicitText('');
    } catch (error) {
      if (!(await onConflict(error, preview.id))) failWith(error, 'The preview could not be revised.');
    } finally { setBusy(''); }
  };

  const choicePayload = useMemo(() => Object.entries(choices).map(([key, value]) => ({
    actionIndex: Number(key),
    ...Object.fromEntries(Object.entries(value).filter(([, v]) => v !== '' && v !== null && v !== undefined)),
  })), [choices]);

  const resolveMetadata = async () => {
    if (!preview?.id) return;
    setBusy('metadata'); say('', '');
    try {
      const next = await resolveJiraWriteMetadata(preview.id, { expectedRevision: preview.revision, choices: choicePayload });
      setMetadata(next);
      setConsent(false); setExplicitText('');
    } catch (error) {
      if (!(await onConflict(error, preview.id))) failWith(error, 'Jira metadata could not be resolved.');
    } finally { setBusy(''); }
  };

  const previewActionsAllowed = Boolean(preview?.operations?.length) && preview.operations.every((operation) => allowedOperations.includes(operation.type)) && (preview.operations.length <= 1 || canBulk);
  const confirmReady = Boolean(preview && previewActionsAllowed && metadata?.confirmationAvailable && metadata.reviewToken &&
    consent && (!metadata.requiresExplicitConfirmation || explicitText.trim() === metadata.explicitConfirmationText));

  const confirm = async () => {
    if (!confirmReady) return;
    setBusy('confirm'); say('', '');
    try {
      const confirmed = await confirmJiraWritePreview(preview.id, {
        expectedRevision: preview.revision,
        reviewToken: metadata.reviewToken,
        confirmed: true,
        ...(metadata.requiresExplicitConfirmation ? { explicitConfirmationText: explicitText.trim() } : {}),
        choices: choicePayload,
      });
      setPreview(confirmed); setMetadata(null);
      const expectedRevision = confirmed.revision;
      await prepareJiraWriteExecution(confirmed.id, { expectedRevision });
      const staged = await stageJiraWriteExecution(confirmed.id, { expectedRevision });
      setExecution(staged);
      say('info', staged?.executionEnabled
        ? 'The reviewed plan is staged. Each Jira step still requires an explicit action.'
        : 'The reviewed plan is durably staged. Backend dispatch is currently disabled; no Jira change has been sent.');
    } catch (error) {
      if (!(await onConflict(error, preview.id))) failWith(error, 'The reviewed plan could not be confirmed or staged.');
    } finally { setBusy(''); }
  };

  const runStep = async (step, kind) => {
    if (!execution?.previewId) return;
    setBusyStep(step.index); say('', '');
    try {
      if (kind === 'recover' || kind === 'rearm') {
        await recoverJiraWriteStep(execution.previewId, step.index, {
          expectedRevision: execution.revision,
          rearmNotSent: kind === 'rearm',
        });
      } else {
        await executeJiraWriteStep(execution.previewId, step.index, {
          expectedRevision: execution.revision,
          planFingerprint: execution.planFingerprint,
        });
      }
      await reloadExecution(execution.previewId);
    } catch (error) {
      if (!(await onConflict(error, execution.previewId))) {
        failWith(error, 'The step outcome is not confirmed. The server ledger was reloaded; do not retry automatically.');
        await reloadExecution(execution.previewId).catch(() => {});
      }
    } finally { setBusyStep(null); }
  };

  const discard = async () => {
    if (!preview?.id || !window.confirm('Discard this Jira preview? No Jira changes will be made.')) return;
    setBusy('discard');
    try {
      await discardJiraWritePreview(preview.id, { expectedRevision: preview.revision });
      clearAll(); setActions([newAction()]); say('info', 'Preview discarded. No Jira change was made.');
    } catch (error) {
      if (!(await onConflict(error, preview.id))) failWith(error, 'The preview could not be discarded.');
    } finally { setBusy(''); }
  };

  const reauthorize = async () => {
    try { window.location.assign(vetAuthorizationUrl(await reauthorizeJiraWriteScope(), 'Jira')); }
    catch (error) { failWith(error, 'Jira write authorization could not be started.'); }
  };

  if (view.status === 'loading') return <div className="st-jw"><LoadingState label="Loading Jira Write…"/></div>;
  if (view.status === 'forbidden') return <div className="st-jw"><ForbiddenState title="Jira Write restricted" message="Your account is not allowed to use the Jira Write agent."/></div>;
  if (view.status === 'error') return <div className="st-jw"><ErrorState error={view.error} onRetry={() => window.location.reload()}/></div>;

  return (
    <div className="st-jw st-view-enter">
      <header className="st-jw__head"><span className="st-eyebrow">JARVIS · WRITE MODE</span><h1>Jira Write</h1>
        <p>Describe the change, select the exact allowed actions, resolve Jira metadata, review the server-issued confirmation, then stage the durable plan. Jarvis never mutates Jira directly.</p></header>
      {canReauthorize && <div className="st-wf-row"><button type="button" className="st-wf-button" onClick={reauthorize}>Re-authorize Jira write access</button><small>Use this if Jira reports a missing or expired write scope.</small></div>}
      {message.text && <div className={`st-wf-banner ${message.kind === 'error' ? 'st-wf-banner--error' : ''}`} role={message.kind === 'error' ? 'alert' : 'status'}>{message.text}</div>}

      {!execution && (
        <section className="st-wf-section" aria-label="Instruction">
          <h3>{preview ? 'Revise the instruction' : '1 · Request'}</h3>
          <label className="st-wf-field">Project<select value={projectId} onChange={(event) => setProjectId(event.target.value)}><option value="">Select a project…</option>{projects.map((project) => <option key={projectIdOf(project)} value={projectIdOf(project)}>{projectNameOf(project)}</option>)}</select></label>
          <label className="st-wf-field">What should change in Jira?<textarea dir="auto" rows={3} maxLength={2000} value={instruction} onChange={(event) => setInstruction(event.target.value)} placeholder="Describe the intended Jira changes. The action list below constrains the AI preview."/></label>
          {!preview && <div className="st-wf-section">
            <div className="st-wf-row"><h4>Allowed actions</h4><button type="button" className="st-wf-button" onClick={() => setActions((current) => current.length < 20 && canBulk ? [...current, newAction(allowedOperations[0])] : current)} disabled={!canBulk || actions.length >= 20}>Add action</button></div>
            {actions.map((action, index) => <div className="st-wf-row" key={index}>
              <label className="st-wf-field">Operation<select value={action.operation} onChange={(event) => changeAction(index, { operation: event.target.value, issueKey: '' })}>{allowedOperations.map((type) => <option key={type} value={type}>{type[0].toUpperCase() + type.slice(1)}</option>)}</select></label>
              {action.operation !== 'create' && <label className="st-wf-field">Existing Jira issue key<input dir="ltr" maxLength={64} value={action.issueKey} onChange={(event) => changeAction(index, { issueKey: event.target.value.toUpperCase() })} placeholder="ERP-142"/></label>}
              {actions.length > 1 && <button type="button" className="st-wf-button st-wf-button--danger" onClick={() => setActions((current) => current.filter((_, i) => i !== index))}>Remove</button>}
            </div>)}
          </div>}
          <div className="st-wf-row"><button type="button" className="st-wf-button st-wf-button--primary" onClick={preview ? revise : generate} disabled={!projectId || !instruction.trim() || Boolean(busy) || (!preview && actions.some((a) => a.operation !== 'create' && !a.issueKey.trim())) || (!preview && !actions.every((a) => allowedOperations.includes(a.operation))) || (!preview && actions.length > 1 && !canBulk)}>{busy === 'preview' || busy === 'revise' ? 'Generating…' : preview ? 'Revise preview' : 'Generate preview'}</button>
            {preview && <button type="button" className="st-wf-button st-wf-button--danger" onClick={discard} disabled={Boolean(busy)}>Discard</button>}</div>
        </section>
      )}

      {preview && !execution && (
        <>
          <section className="st-wf-section" aria-label="Preview">
            <h3>2 · Server preview <small>revision {preview.revision}</small></h3>
            {preview.status === 'clarification' && <div className="st-wf-banner" role="status">{preview.question || 'The assistant needs clarification before it can prepare a plan.'}</div>}
            <ol className="st-jw__ops">{preview.operations.map((op, index) => (
              <li key={op.id || index}><span className="st-ledger__badge">{op.type}</span><div dir="auto"><strong>{op.issueKey || 'New Jira issue'}{op.summary ? ` · ${op.summary}` : ''}</strong>
                {op.description && <small>{op.description}</small>}{op.subtasks.length > 0 && <small>{op.subtasks.length} proposed subtask(s)</small>}
                {op.blockers.map((blocker) => <small key={blocker} className="st-ledger__error">{blocker}</small>)}</div></li>
            ))}</ol>
            <div className="st-wf-row"><button type="button" className="st-wf-button st-wf-button--primary" onClick={resolveMetadata} disabled={Boolean(busy) || !preview.operations.length}>{busy === 'metadata' ? 'Checking Jira metadata…' : 'Resolve Jira metadata'}</button></div>
          </section>
          {metadata && (
            <section className="st-wf-section" aria-label="Jira metadata">
              <h3>3 · Resolve Jira metadata</h3>
              {metadata.actions.map((action) => (
                <div className="st-wf-section" key={action.actionIndex}>
                  <h4>Action {action.actionIndex + 1} · {action.operation} {action.issueKey && `· ${action.issueKey}`}</h4>
                  {action.targetSummary && <p dir="auto">{action.targetSummary}</p>}
                  {action.issueTypes.length > 0 && <label className="st-wf-field">Issue type<select value={choices[action.actionIndex]?.issueTypeId || action.issueTypeId} onChange={(event) => updateChoice(action.actionIndex, { issueTypeId: event.target.value })}><option value="">Select issue type…</option>{action.issueTypes.map((option) => <option key={option.id} value={option.id}>{option.name}</option>)}</select></label>}
                  {action.subtaskTypes.length > 0 && <label className="st-wf-field">Subtask type<select value={choices[action.actionIndex]?.subtaskTypeId || action.subtaskTypeId} onChange={(event) => updateChoice(action.actionIndex, { subtaskTypeId: event.target.value })}><option value="">Select subtask type…</option>{action.subtaskTypes.map((option) => <option key={option.id} value={option.id}>{option.name}</option>)}</select></label>}
                  {action.operation === 'assign' && <>
                    <label className="st-wf-field">Search assignable Jira users<input type="search" value={choices[action.actionIndex]?.assigneeSearch || action.assigneeSearch} onChange={(event) => updateChoice(action.actionIndex, { assigneeSearch: event.target.value, assigneeStartAt: 0, assigneeAccountId: '' })} placeholder="Search by display name"/></label>
                    {action.assignees.length > 0 && <label className="st-wf-field">Select account ID<select value={choices[action.actionIndex]?.assigneeAccountId || action.assigneeAccountId} onChange={(event) => updateChoice(action.actionIndex, { assigneeAccountId: event.target.value })}><option value="">Select a Jira account…</option>{action.assignees.map((option) => <option key={option.id} value={option.id}>{option.name}</option>)}</select></label>}
                    {action.nextAssigneeStartAt != null && <button type="button" className="st-wf-button" onClick={() => updateChoice(action.actionIndex, { assigneeStartAt: action.nextAssigneeStartAt })}>Load more assignees</button>}
                  </>}
                  {action.operation === 'transition' && action.transitions.length > 0 && <label className="st-wf-field">Transition<select value={choices[action.actionIndex]?.transitionId || action.transitionId} onChange={(event) => updateChoice(action.actionIndex, { transitionId: event.target.value })}><option value="">Select transition…</option>{action.transitions.map((option) => <option key={option.id} value={option.id}>{option.name}{option.destination ? ` → ${option.destination}` : ''}</option>)}</select></label>}
                  {action.blockers.map((blocker) => <div className="st-wf-banner st-wf-banner--error" role="alert" key={blocker}>{blocker}</div>)}
                </div>
              ))}
              {!previewActionsAllowed && <div className="st-wf-banner st-wf-banner--error">This preview includes an operation or bulk action that your current effective permissions do not allow. Remove or revise it before confirmation.</div>}
              {metadata.requiresExplicitConfirmation && <label className="st-wf-field">Type the exact server confirmation phrase: <strong>{metadata.explicitConfirmationText}</strong><input type="text" dir="ltr" value={explicitText} onChange={(event) => { setExplicitText(event.target.value); setConsent(false); }}/></label>}
              {metadata.confirmationAvailable && <label className="st-wf-confirm"><input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)}/><span>I reviewed this exact server-validated Jira plan and authorize confirmation of this revision.</span></label>}
              <div className="st-wf-row"><button type="button" className="st-wf-button" onClick={resolveMetadata} disabled={Boolean(busy)}>{busy === 'metadata' ? 'Rechecking…' : 'Validate selections again'}</button>
                <button type="button" className="st-wf-button st-wf-button--primary" onClick={confirm} disabled={!confirmReady || Boolean(busy)}>{busy === 'confirm' ? 'Confirming…' : 'Confirm reviewed plan'}</button></div>
            </section>
          )}
        </>
      )}

      {execution && (
        <section className="st-wf-section">
          <h3>4 · Durable execution ledger</h3>
          <p>Execution status is read from the backend. No step is retried automatically. Ambiguous outcomes must be reconciled first.</p>
          <ExecutionLedger publication={{
            ...execution,
            dispatchLocked: !execution.executionEnabled,
            completed: execution.executionState === 'succeeded',
            steps: execution.steps.map((step) => ({
              ...step, kind: step.parentStepIndex == null ? 'parent' : 'subtask', ordinal: step.actionIndex,
              title: step.operation, jiraKey: step.resultIssueKey || '', jiraUrl: '', assigneeName: '',
              error: step.httpStatus ? `HTTP ${step.httpStatus}` : '',
            })),
          }} busyStep={busyStep} executionEnabled={execution.executionEnabled}
            onRecover={(step) => runStep(step, 'recover')}
            onExecute={(step, rearm) => runStep(step, rearm ? 'rearm' : 'execute')}/>
          <div className="st-wf-row"><button type="button" className="st-wf-button" onClick={() => reloadExecution(execution.previewId)} disabled={Boolean(busyStep)}>Refresh ledger</button></div>
        </section>
      )}
    </div>
  );
}
