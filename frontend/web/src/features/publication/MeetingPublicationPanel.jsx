import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import ExecutionLedger from '../shared/ExecutionLedger.jsx';
import { canComplete, nextExecutableStep } from '../shared/executionModel.js';
import { classifyError, errorMessage, isSilentError } from '../../lib/errors.js';
import { sessionScope } from '../../lib/sessionScope.js';
import { LoadingState } from '../../components/common/StateViews.jsx';
import {
  completeDraftPublication, executeDraftStep, getDraftPublication, prepareDraftPublication, recoverDraftStep, stageDraftPublication,
} from './meetingPublicationService.js';

// Persistent, durable workflow UI. Rules enforced here:
//  * "Stage" saves the plan only. It never claims a Jira issue exists.
//  * Every Jira step is sent by an explicit click, one at a time, in order.
//  * A 409 reloads server state and shows it; mutations are NEVER retried automatically.
//  * Ambiguous outcomes (claimed/sending/unknown) can only be reconciled, never re-sent.
export default function MeetingPublicationPanel({ meetingId, draft, onClose, onChanged }) {
  const [state, setState] = useState({ status: 'loading', publication: null, preparation: null, error: '', notice: '' });
  const [busy, setBusy] = useState('');
  const [busyStep, setBusyStep] = useState(null);
  const [form, setForm] = useState({ issueTypeId: '', parentAssignee: '', subtaskAssignees: {}, confirmed: false, query: '' });
  const alive = useRef(true);
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  useEffect(() => sessionScope.registerCache(() => onClose?.()), [onClose]);

  const fail = useCallback((error, fallback) => {
    if (isSilentError(error)) return;
    setState((current) => ({ ...current, error: errorMessage(error, fallback), notice: '' }));
  }, []);

  // Restore an existing publication (browser refresh, another device). 404 = nothing staged yet.
  const reload = useCallback(async ({ quiet = false } = {}) => {
    try {
      const publication = await getDraftPublication(meetingId, draft.id);
      if (!alive.current) return null;
      setState((current) => ({ ...current, status: 'ready', publication, error: quiet ? current.error : '' }));
      return publication;
    } catch (error) { if (alive.current) { fail(error, 'The publication could not be loaded.'); setState((current) => ({ ...current, status: 'ready' })); } return null; }
  }, [meetingId, draft.id, fail]);
  useEffect(() => { reload(); }, [reload]);

  // Any 409 means the server state moved: reload and show it. We do not replay the mutation.
  const handleConflict = useCallback(async (error, message) => {
    if (classifyError(error) !== 'conflict') return false;
    await reload({ quiet: true });
    setState((current) => ({ ...current, error: message || 'This publication changed on the server. It was reloaded; review it before continuing.', preparation: current.publication ? null : current.preparation }));
    return true;
  }, [reload]);

  const prepare = async (cursor = '', query = form.query) => {
    setBusy('prepare'); setState((current) => ({ ...current, error: '' }));
    try {
      const preparation = await prepareDraftPublication(meetingId, draft.id, { draftRevision: draft.revision ?? draft.updatedAt ?? undefined, assigneeQuery: query || undefined, assigneeCursor: cursor || undefined });
      if (!alive.current) return;
      setState((current) => ({ ...current, preparation: cursor && current.preparation ? { ...preparation, assignees: { ...preparation.assignees, items: [...current.preparation.assignees.items, ...preparation.assignees.items] } } : preparation }));
      setForm((current) => ({ ...current, issueTypeId: current.issueTypeId || preparation.issueTypes.find((item) => !item.subtask)?.id || '' }));
    } catch (error) { if (!(await handleConflict(error, 'The draft changed since you opened it. Close this window and review the latest draft.'))) fail(error, 'The publication could not be prepared.'); }
    finally { if (alive.current) setBusy(''); }
  };

  const prep = state.preparation;
  const allSubtasksAssigned = prep ? prep.subtasks.every((subtask) => form.subtaskAssignees[subtask.ordinal]) : false;
  const canStage = Boolean(prep) && prep.blockers.length === 0 && form.issueTypeId && form.parentAssignee && allSubtasksAssigned && form.confirmed;

  const stage = async () => {
    if (!canStage) return;
    setBusy('stage');
    try {
      const publication = await stageDraftPublication(meetingId, draft.id, {
        requestId: prep.requestId || undefined, payloadFingerprint: prep.payloadFingerprint || undefined, draftRevision: prep.draftRevision || undefined,
        issueTypeId: form.issueTypeId,
        parentAssigneeAccountId: form.parentAssignee, // verified Jira Account ID, never a name or e-mail
        subtasks: prep.subtasks.map((subtask) => ({ ordinal: subtask.ordinal, assigneeAccountId: form.subtaskAssignees[subtask.ordinal] })),
        confirmed: true,
      });
      if (!alive.current) return;
      setState((current) => ({ ...current, publication, preparation: null, notice: 'Plan saved. No Jira issue has been created yet: each step must be sent explicitly.' }));
      onChanged?.();
    } catch (error) { if (!(await handleConflict(error))) fail(error, 'The plan could not be saved.'); }
    finally { if (alive.current) setBusy(''); }
  };

  const publication = state.publication;
  const body = useMemo(() => ({ requestId: publication?.requestId, payloadFingerprint: publication?.payloadFingerprint }), [publication]);

  const runStep = async (step, kind) => {
    setBusyStep(step.index); setState((current) => ({ ...current, error: '', notice: '' }));
    try {
      if (kind === 'recover') await recoverDraftStep(meetingId, draft.id, step.index, body);
      else await executeDraftStep(meetingId, draft.id, step.index, { ...body, rearm: kind === 'rearm' || undefined });
      await reload({ quiet: true }); onChanged?.();
    } catch (error) {
      // The request may or may not have reached Jira (timeout/network). Show the SERVER's ledger, not a guess.
      if (!(await handleConflict(error))) {
        fail(error, 'The step outcome is not confirmed. The ledger was reloaded; reconcile the step if it is marked unknown.');
        await reload({ quiet: true });
      }
    } finally { if (alive.current) setBusyStep(null); }
  };

  const complete = async () => {
    setBusy('complete');
    try { await completeDraftPublication(meetingId, draft.id, { ...body, acknowledged: true }); await reload({ quiet: true }); onChanged?.(); setState((current) => ({ ...current, notice: 'Publication acknowledged.' })); }
    catch (error) { if (!(await handleConflict(error))) fail(error, 'The publication could not be completed.'); }
    finally { if (alive.current) setBusy(''); }
  };

  const executionEnabled = import.meta.env.VITE_PUBLICATION_EXECUTION_ENABLED !== 'false';
  return (
    <div className="st-wf-overlay" role="presentation">
      <section className="st-wf-dialog" role="dialog" aria-modal="true" aria-labelledby="st-pub-title">
        <header><div><span className="st-section-label">JIRA PUBLICATION</span><h2 id="st-pub-title" dir="auto">{draft.title}</h2><p>Publication is a saved, auditable plan executed step by step. Jira Done is never inferred from a saved plan.</p></div><button type="button" className="st-wf-close" onClick={onClose} aria-label="Close">×</button></header>
        {state.error && <div className="st-wf-banner st-wf-banner--error" role="alert">{state.error}</div>}
        {state.notice && <div className="st-wf-banner" role="status">{state.notice}</div>}
        {state.status === 'loading' && <LoadingState label="Loading publication…"/>}

        {state.status === 'ready' && !publication && !prep && (
          <div className="st-wf-section"><h3>1 · Prepare</h3><p>Load live Jira metadata, validate the draft and preview the parent issue and subtasks. Nothing is created in Jira.</p>
            <div className="st-wf-row"><button type="button" className="st-wf-button st-wf-button--primary" onClick={() => prepare()} disabled={busy === 'prepare'}>{busy === 'prepare' ? 'Preparing…' : 'Prepare publication'}</button></div></div>
        )}

        {prep && !publication && (
          <>
            <div className="st-wf-section"><h3>Preview</h3><p dir="auto"><strong>Parent:</strong> {prep.parent.title || draft.title}</p>
              <ol>{prep.subtasks.map((subtask) => <li key={subtask.ordinal} dir="auto">{subtask.title}</li>)}</ol></div>
            {prep.blockers.length > 0 && <div className="st-wf-section"><h3>Blocked</h3><ul className="st-wf-blockers">{prep.blockers.map((blocker) => <li key={blocker} dir="auto">{blocker}</li>)}</ul></div>}
            <div className="st-wf-section"><h3>2 · Issue type and assignees</h3>
              <label className="st-wf-field">Issue type<select value={form.issueTypeId} onChange={(event) => setForm({ ...form, issueTypeId: event.target.value })}><option value="">Select…</option>{prep.issueTypes.filter((item) => !item.subtask).map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}</select></label>
              <label className="st-wf-field">Find a Jira user<input type="search" value={form.query} onChange={(event) => setForm({ ...form, query: event.target.value })} onKeyDown={(event) => { if (event.key === 'Enter') { event.preventDefault(); prepare('', form.query); } }} placeholder="Name, then press Enter"/></label>
              <label className="st-wf-field">Parent issue assignee<select value={form.parentAssignee} onChange={(event) => setForm({ ...form, parentAssignee: event.target.value })}><option value="">Select a verified Jira user…</option>{prep.assignees.items.map((user) => <option key={user.accountId} value={user.accountId}>{user.name}</option>)}</select></label>
              {prep.subtasks.map((subtask) => <label className="st-wf-field" key={subtask.ordinal}><span dir="auto">Subtask {subtask.ordinal + 1}: {subtask.title}</span><select value={form.subtaskAssignees[subtask.ordinal] || ''} onChange={(event) => setForm({ ...form, subtaskAssignees: { ...form.subtaskAssignees, [subtask.ordinal]: event.target.value } })}><option value="">Select a verified Jira user…</option>{prep.assignees.items.map((user) => <option key={user.accountId} value={user.accountId}>{user.name}</option>)}</select></label>)}
              {prep.assignees.nextCursor && <div className="st-wf-row"><button type="button" className="st-wf-button" onClick={() => prepare(prep.assignees.nextCursor)} disabled={busy === 'prepare'}>Load more users</button></div>}
            </div>
            <label className="st-wf-confirm"><input type="checkbox" checked={form.confirmed} onChange={(event) => setForm({ ...form, confirmed: event.target.checked })}/><span>I confirm this plan. Saving it does not create anything in Jira; each issue is created only when I send its step.</span></label>
            <div className="st-wf-row"><button type="button" className="st-wf-button st-wf-button--primary" onClick={stage} disabled={!canStage || busy === 'stage'}>{busy === 'stage' ? 'Saving…' : 'Save plan (stage)'}</button><button type="button" className="st-wf-button" onClick={() => setState((current) => ({ ...current, preparation: null }))}>Back</button></div>
          </>
        )}

        {publication && (
          <>
            <ExecutionLedger publication={publication} busyStep={busyStep} executionEnabled={executionEnabled}
              onExecute={(step, rearm) => runStep(step, rearm ? 'rearm' : 'execute')} onRecover={(step) => runStep(step, 'recover')}/>
            {publication.aiCompletionSynced === false && publication.completed && <div className="st-wf-banner" role="status"><strong>AI follow-up pending</strong><span>The Jira work is complete, but the assistant has not synced the result yet. It will catch up automatically.</span></div>}
            <div className="st-wf-row">
              <button type="button" className="st-wf-button" onClick={() => reload()} disabled={busyStep !== null}>Refresh status</button>
              {canComplete(publication) && <button type="button" className="st-wf-button st-wf-button--primary" onClick={complete} disabled={busy === 'complete'}>{busy === 'complete' ? 'Completing…' : 'Acknowledge and complete'}</button>}
              {!nextExecutableStep(publication) && !canComplete(publication) && !publication.completed && <small>Waiting on an ambiguous or locked step.</small>}
            </div>
          </>
        )}
      </section>
    </div>
  );
}
