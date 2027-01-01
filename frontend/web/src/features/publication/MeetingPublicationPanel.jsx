import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import ExecutionLedger from '../shared/ExecutionLedger.jsx';
import { classifyError, errorMessage, isSilentError } from '../../lib/errors.js';
import { sessionScope } from '../../lib/sessionScope.js';
import { LoadingState } from '../../components/common/StateViews.jsx';
import {
  completeDraftPublication, executeDraftStep, getDraftPublication, prepareDraftPublication,
  recoverDraftStep, stageDraftPublication,
} from './meetingPublicationService.js';

function secureRequestId() {
  if (!globalThis.crypto?.getRandomValues) throw new Error('A secure browser random generator is required to prepare publication.');
  if (typeof globalThis.crypto.randomUUID === 'function') return globalThis.crypto.randomUUID();
  const bytes = globalThis.crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = [...bytes].map((value) => value.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

function assigneeChoicesFor(form) {
  return Object.entries(form.assigneeChoices).map(([ordinalText, choice]) => {
    const ordinal = Number(ordinalText);
    if (choice.accountId) return { ordinal, accountId: choice.accountId };
    if (choice.search?.trim()) return { ordinal, search: choice.search.trim(), startAt: Number(choice.startAt) || 0 };
    return null;
  }).filter(Boolean).sort((a, b) => a.ordinal - b.ordinal);
}

export default function MeetingPublicationPanel({ meetingId, draft, onClose, onChanged }) {
  const draftRevision = Number(draft?.revision ?? draft?.Revision);
  const revisionValid = Number.isInteger(draftRevision) && draftRevision >= 0;
  const [state, setState] = useState({ status: 'loading', publication: null, preparation: null, error: '', notice: '' });
  const [busy, setBusy] = useState('');
  const [busyStep, setBusyStep] = useState(null);
  const [requestId, setRequestId] = useState('');
  const [form, setForm] = useState({
    parentIssueTypeId: '',
    subtaskIssueTypeId: '',
    assigneeChoices: {},
    assigneeSearch: {},
    confirmed: false,
  });
  const alive = useRef(true);

  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  useEffect(() => sessionScope.registerCache(() => onClose?.()), [onClose]);

  const fail = useCallback((error, fallback) => {
    if (!isSilentError(error)) setState((current) => ({ ...current, error: errorMessage(error, fallback), notice: '' }));
  }, []);

  const reload = useCallback(async ({ quiet = false } = {}) => {
    try {
      const publication = await getDraftPublication(meetingId, draft.id);
      if (!alive.current) return null;
      setState((current) => ({ ...current, status: 'ready', publication, error: quiet ? current.error : '' }));
      return publication;
    } catch (error) {
      if (alive.current) {
        fail(error, 'The publication could not be loaded.');
        setState((current) => ({ ...current, status: 'ready' }));
      }
      return null;
    }
  }, [meetingId, draft.id, fail]);

  useEffect(() => { reload(); }, [reload]);

  const handleConflict = useCallback(async (error, message) => {
    if (classifyError(error) !== 'conflict') return false;
    await reload({ quiet: true });
    setState((current) => ({
      ...current,
      preparation: null,
      error: message || 'The approved draft or publication changed. Latest state was loaded; close and reopen this draft before preparing again.',
      notice: '',
    }));
    setRequestId('');
    setForm((current) => ({ ...current, confirmed: false }));
    onChanged?.();
    return true;
  }, [reload, onChanged]);

  const buildRequest = (nextForm, id) => ({
    expectedRevision: draftRevision,
    requestId: id,
    ...(nextForm.parentIssueTypeId ? { parentIssueTypeId: nextForm.parentIssueTypeId } : {}),
    ...(nextForm.subtaskIssueTypeId ? { subtaskIssueTypeId: nextForm.subtaskIssueTypeId } : {}),
    assigneeChoices: assigneeChoicesFor(nextForm),
  });

  const prepare = async (patch = {}) => {
    if (busy) return;
    if (!revisionValid) {
      setState((current) => ({ ...current, error: 'The approved draft revision is missing. Reload Meeting AI before preparing publication.' }));
      return;
    }
    let id = requestId;
    try { if (!id) id = secureRequestId(); }
    catch (error) { fail(error, 'A secure request ID could not be generated.'); return; }
    const nextForm = {
      ...form,
      ...patch,
      assigneeChoices: { ...form.assigneeChoices, ...(patch.assigneeChoices || {}) },
      assigneeSearch: { ...form.assigneeSearch, ...(patch.assigneeSearch || {}) },
      confirmed: false,
    };
    setForm(nextForm);
    setRequestId(id);
    setBusy('prepare');
    setState((current) => ({ ...current, error: '', notice: '' }));
    try {
      const preparation = await prepareDraftPublication(meetingId, draft.id, buildRequest(nextForm, id));
      if (!alive.current) return;
      setState((current) => ({ ...current, preparation, error: '' }));
      setForm((current) => ({
        ...current,
        parentIssueTypeId: current.parentIssueTypeId || preparation.parentIssueTypeId,
        subtaskIssueTypeId: current.subtaskIssueTypeId || preparation.subtaskIssueTypeId,
      }));
    } catch (error) {
      if (!(await handleConflict(error, 'The draft changed while it was being prepared. Reloaded the latest state; review it before starting a new publication attempt.'))) {
        setState((current) => ({ ...current, preparation: null }));
        fail(error, 'The publication could not be prepared.');
      }
    } finally { if (alive.current) setBusy(''); }
  };

  const prep = state.preparation;
  const canStage = Boolean(!busy && prep && prep.readyForStaging && prep.blockers.length === 0 &&
    form.parentIssueTypeId && (!prep.subtasks.length || form.subtaskIssueTypeId) &&
    prep.payloadFingerprint && requestId && form.confirmed);

  const stage = async () => {
    if (!canStage) return;
    setBusy('stage');
    setState((current) => ({ ...current, error: '', notice: '' }));
    try {
      const publication = await stageDraftPublication(meetingId, draft.id, {
        ...buildRequest(form, requestId),
        assigneeChoices: assigneeChoicesFor(form).filter((choice) => choice.accountId),
        payloadFingerprint: prep.payloadFingerprint,
      });
      if (!alive.current) return;
      setState((current) => ({
        ...current,
        publication,
        preparation: null,
        notice: publication?.publicationEnabled
          ? 'The plan is staged. No Jira issue exists until each step is explicitly executed.'
          : 'The plan is durably staged in SynTrace. Backend Jira publication is disabled; no Jira issue has been created.',
      }));
      onChanged?.();
    } catch (error) {
      if (!(await handleConflict(error))) {
        fail(error, 'The stage outcome may be unknown. The durable publication status was reloaded; do not create a new publication attempt.');
        await reload({ quiet: true });
      }
    } finally { if (alive.current) setBusy(''); }
  };

  const publication = state.publication;
  const body = useMemo(() => publication ? ({
    expectedRevision: publication.approvedRevision,
    requestId: publication.requestId,
    payloadFingerprint: publication.payloadFingerprint,
  }) : null, [publication]);

  const runStep = async (step, kind) => {
    if (!body) return;
    setBusyStep(step.index);
    setState((current) => ({ ...current, error: '', notice: '' }));
    try {
      if (kind === 'recover' || kind === 'rearm') {
        const result = await recoverDraftStep(meetingId, draft.id, step.index, {
          ...body,
          rearmNotSent: kind === 'rearm',
        });
        if (result?.observation) {
          setState((current) => ({ ...current, notice: `Recovery observation: ${result.observation}. The ledger remains authoritative.` }));
        }
      } else {
        await executeDraftStep(meetingId, draft.id, step.index, body);
      }
      await reload({ quiet: true });
      onChanged?.();
    } catch (error) {
      if (!(await handleConflict(error))) {
        fail(error, 'The step outcome is not confirmed. The ledger was reloaded; do not retry automatically.');
        await reload({ quiet: true });
      }
    } finally { if (alive.current) setBusyStep(null); }
  };

  const complete = async () => {
    if (!body || publication?.published !== true || publication?.aiCompletionSynced !== false) return;
    setBusy('complete');
    try {
      const updated = await completeDraftPublication(meetingId, draft.id, body);
      setState((current) => ({ ...current, publication: updated, notice: updated?.aiCompletionSynced ? 'AI completion synchronized.' : 'Completion acknowledgement is still pending.' }));
      onChanged?.();
    } catch (error) {
      if (!(await handleConflict(error))) {
        fail(error, 'Completion synchronization could not be confirmed. The publication status was reloaded; do not recreate Jira issues.');
        await reload({ quiet: true });
      }
    } finally { if (alive.current) setBusy(''); }
  };

  return (
    <div className="st-wf-overlay" role="presentation">
      <section className="st-wf-dialog" role="dialog" aria-modal="true" aria-labelledby="st-pub-title">
        <header><div><span className="st-section-label">JIRA PUBLICATION</span><h2 id="st-pub-title" dir="auto">{draft.title}</h2><p>Revisioned preparation, explicit assignee selection and a durable publication ledger. Staging does not create Jira issues.</p></div><button type="button" className="st-wf-close" onClick={onClose} aria-label="Close">×</button></header>
        {state.error && <div className="st-wf-banner st-wf-banner--error" role="alert">{state.error}</div>}
        {state.notice && <div className="st-wf-banner" role="status">{state.notice}</div>}
        {state.status === 'loading' && <LoadingState label="Loading publication…"/>}

        {state.status === 'ready' && !publication && !prep && (
          <div className="st-wf-section"><h3>1 · Prepare</h3><p>Read the approved draft and current Jira metadata. The request ID is generated once and reused for this preparation and stage attempt.</p>
            {!revisionValid && <div className="st-wf-banner st-wf-banner--error" role="alert">The draft revision is missing. Refresh the meeting before continuing.</div>}
            <div className="st-wf-row"><button type="button" className="st-wf-button st-wf-button--primary" onClick={() => prepare()} disabled={!revisionValid || Boolean(busy)}>{busy === 'prepare' ? 'Preparing…' : 'Prepare publication'}</button></div>
          </div>
        )}

        {prep && !publication && (
          <>
            <div className="st-wf-section"><h3>Preview · {prep.projectKey || 'Jira project'}</h3><p dir="auto"><strong>Parent:</strong> {prep.title || draft.title}</p>
              {prep.description && <p dir="auto">{prep.description}</p>}
              {prep.acceptance.length > 0 && <ul>{prep.acceptance.map((item, index) => <li key={index} dir="auto">{item}</li>)}</ul>}
              {prep.subtasks.length > 0 && <ol>{prep.subtasks.map((subtask) => <li key={subtask.ordinal} dir="auto">{subtask.title}{subtask.tag ? ` · ${subtask.tag}` : ''}</li>)}</ol>}
            </div>
            {prep.blockers.length > 0 && <div className="st-wf-section"><h3>Validation blockers</h3><ul className="st-wf-blockers">{prep.blockers.map((blocker, index) => <li key={`${blocker.code}-${index}`} dir="auto"><strong>{blocker.code}</strong>{blocker.field ? ` · ${blocker.field}` : ''}{blocker.detail ? ` · ${blocker.detail}` : ''}</li>)}</ul></div>}
            <div className="st-wf-section"><h3>2 · Jira issue types and assignees</h3>
              <label className="st-wf-field">Parent issue type<select disabled={Boolean(busy)} value={form.parentIssueTypeId} onChange={(event) => prepare({ parentIssueTypeId: event.target.value })}><option value="">Select a parent issue type…</option>{prep.parentIssueTypes.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></label>
              {prep.subtasks.length > 0 && <label className="st-wf-field">Subtask issue type<select disabled={Boolean(busy)} value={form.subtaskIssueTypeId} onChange={(event) => prepare({ subtaskIssueTypeId: event.target.value })}><option value="">Select a subtask issue type…</option>{prep.subtaskIssueTypes.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></label>}
              {prep.subtaskAssignees.map((subtask) => {
                const selected = form.assigneeChoices[subtask.ordinal] || {};
                const search = form.assigneeSearch[subtask.ordinal] ?? subtask.suggestedName;
                return <div className="st-wf-section" key={subtask.ordinal}>
                  <strong dir="auto">Subtask {subtask.ordinal + 1}: {subtask.suggestedName || prep.subtasks.find((item) => item.ordinal === subtask.ordinal)?.title}</strong>
                  <label className="st-wf-field">Search assignable Jira users<input type="search" value={search || ''} onChange={(event) => setForm((current) => ({ ...current, assigneeSearch: { ...current.assigneeSearch, [subtask.ordinal]: event.target.value } }))} placeholder="Search by display name"/></label>
                  <button type="button" className="st-wf-button" onClick={() => prepare({ assigneeChoices: { [subtask.ordinal]: { search: search || '', startAt: 0 } } })} disabled={!search?.trim() || Boolean(busy)}>Search users</button>
                  {subtask.options.length > 0 && <label className="st-wf-field">Choose Jira account ID<select disabled={Boolean(busy)} value={selected.accountId || subtask.selectedAccountId || ''} onChange={(event) => prepare({ assigneeChoices: { [subtask.ordinal]: { accountId: event.target.value } } })}><option value="">Select a user explicitly…</option>{subtask.options.map((option) => <option key={option.accountId} value={option.accountId}>{option.displayName}</option>)}</select></label>}
                  {subtask.nextStartAt != null && <button type="button" className="st-wf-button" onClick={() => prepare({ assigneeChoices: { [subtask.ordinal]: { search: search || '', startAt: subtask.nextStartAt } } })} disabled={Boolean(busy)}>Load more users</button>}
                  {subtask.searchLimited && <small>Jira user search is paginated. No user is selected automatically.</small>}
                </div>;
              })}
              <div className="st-wf-row"><button type="button" className="st-wf-button" onClick={() => prepare()} disabled={Boolean(busy)}>{busy === 'prepare' ? 'Validating…' : 'Re-validate selections'}</button></div>
            </div>
            <label className="st-wf-confirm"><input type="checkbox" disabled={Boolean(busy)} checked={form.confirmed} onChange={(event) => setForm((current) => ({ ...current, confirmed: event.target.checked }))}/><span>I reviewed this exact approved draft, the selected Jira issue types and explicit assignee account IDs. Save a durable plan only; this does not create Jira issues.</span></label>
            <div className="st-wf-row"><button type="button" className="st-wf-button st-wf-button--primary" onClick={stage} disabled={!canStage || busy === 'stage'}>{busy === 'stage' ? 'Staging…' : 'Stage publication plan'}</button><button type="button" className="st-wf-button" disabled={Boolean(busy)} onClick={() => setState((current) => ({ ...current, preparation: null }))}>Back</button></div>
          </>
        )}

        {publication && (
          <>
            <div className="st-wf-section"><h3>Publication status · {publication.status}</h3>
              <p>Plan ID: <code>{publication.publicationId}</code></p>
              {publication.jiraKey && <p>Verified parent Jira issue: <strong dir="ltr">{publication.jiraKey}</strong></p>}
              {publication.subtaskKeys.length > 0 && <p>Verified subtasks: {publication.subtaskKeys.join(', ')}</p>}
              {publication.status === 'outcomeUnknown' && <div className="st-wf-banner st-wf-banner--error" role="alert">The result is unknown. Reconcile the existing step; do not create a new publication.</div>}
              {publication.status === 'completionPending' && <div className="st-wf-banner" role="status">Jira issues are already created. Only AI completion synchronization remains; do not recreate any issue.</div>}
              {!publication.publicationEnabled && <div className="st-wf-banner st-wf-banner--locked" role="status">Backend publication execution is disabled pending reservation, transport and security validation. The staged plan is preserved; no Jira issue has been sent.</div>}
            </div>
            <ExecutionLedger publication={publication} busyStep={busyStep}
              executionEnabled={publication.publicationEnabled}
              onExecute={(step, rearm) => runStep(step, rearm ? 'rearm' : 'execute')}
              onRecover={(step) => runStep(step, 'recover')}/>
            {publication.published && publication.aiCompletionSynced === false && <div className="st-wf-row"><button type="button" className="st-wf-button st-wf-button--primary" onClick={complete} disabled={busy === 'complete'}>{busy === 'complete' ? 'Synchronizing…' : 'Acknowledge AI completion'}</button></div>}
            <div className="st-wf-row"><button type="button" className="st-wf-button" onClick={() => reload()} disabled={busyStep !== null || Boolean(busy)}>Refresh publication status</button></div>
          </>
        )}
      </section>
    </div>
  );
}
