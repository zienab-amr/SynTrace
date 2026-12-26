// Shared, PURE model for durable multi-step Jira executions (Meeting publication + Jira Write agent).
// Everything here is deterministic so it can be unit-tested; the backend ledger remains the source of truth.
//
// Step outcome states (server-reported, never inferred by the client):
//   pending   not attempted yet
//   claimed   the server reserved the step, nothing sent yet      -> ambiguous until reconciled
//   sending   the request to Jira is in flight                     -> ambiguous until reconciled
//   succeeded Jira confirmed (verified key/link)                    -> terminal, NEVER re-executed
//   rejected  Jira definitively refused                             -> terminal, needs a new plan
//   notSent   definitely never reached Jira                         -> may be explicitly re-armed
//   unknown   outcome could not be determined                       -> recover/reconcile ONLY, never auto-retry
export const STEP_STATES = Object.freeze(['pending', 'claimed', 'sending', 'succeeded', 'rejected', 'notSent', 'unknown']);
const AMBIGUOUS = new Set(['claimed', 'sending', 'unknown']);
const TERMINAL = new Set(['succeeded', 'rejected']);

export function normalizeStepState(value) {
  const key = String(value ?? '').replace(/[\s_-]/g, '').toLowerCase();
  const match = { pending: 'pending', claimed: 'claimed', sending: 'sending', succeeded: 'succeeded', success: 'succeeded', completed: 'succeeded', rejected: 'rejected', failed: 'rejected', notsent: 'notSent', unsent: 'notSent', unknown: 'unknown', ambiguous: 'unknown' }[key];
  return match || 'unknown'; // an unrecognised state is treated as ambiguous, never as success
}

export const isAmbiguous = (step) => AMBIGUOUS.has(step.state);
export const isTerminal = (step) => TERMINAL.has(step.state);

/**
 * The only step the UI may offer to execute. Rules:
 *  - nothing while the dispatch is locked/unapproved, or while any step is ambiguous (must be recovered first)
 *  - strictly sequential: the first step that is not succeeded; every step before it must be succeeded
 *  - a rejected step blocks the rest (a new plan is required)
 *  - a succeeded parent is never executed again, even if a later subtask failed
 */
export function nextExecutableStep(publication) {
  if (!publication || publication.dispatchLocked || publication.completed) return null;
  const steps = [...publication.steps].sort((a, b) => a.index - b.index);
  if (steps.some(isAmbiguous)) return null;
  for (const step of steps) {
    if (step.state === 'succeeded') continue;
    if (step.state === 'pending') return { step, rearm: false };
    if (step.state === 'notSent') return { step, rearm: true }; // explicit re-arm required
    return null; // rejected (or anything else): stop
  }
  return null;
}

export const recoverableSteps = (publication) => (publication?.steps || []).filter(isAmbiguous);

export function canComplete(publication) {
  if (!publication || publication.completed) return false;
  if (publication.steps.some(isAmbiguous)) return false;
  return publication.steps.length > 0 && publication.steps.every((step) => isTerminal(step) || step.state === 'notSent');
}

export function summarize(publication) {
  const counts = Object.fromEntries(STEP_STATES.map((state) => [state, 0]));
  (publication?.steps || []).forEach((step) => { counts[step.state] += 1; });
  const partial = counts.succeeded > 0 && counts.succeeded < (publication?.steps.length || 0);
  return { counts, partial, parentSucceeded: Boolean(publication?.steps.find((step) => step.kind === 'parent' && step.state === 'succeeded')) };
}

/** Jira keys and links are only displayed when they look verified: PROJ-123 and an https URL. */
export const isJiraKey = (value) => typeof value === 'string' && /^[A-Z][A-Z0-9_]{1,19}-\d{1,9}$/.test(value);
