// Session scope: the single place that knows "which session / permission snapshot is this data from".
//
// Why: after logout, account switching, organization switching or a permission revocation, a response that
// was already in flight (or a cache that was already filled) must NEVER reach the screen. Every protected
// request captures the epoch when it starts; if the epoch moved by the time the response arrives, the
// response is discarded (StaleSessionError) instead of being rendered.
//
//   reset(reason)      logout / session revoked / account or organization switch.
//                      Bumps the epoch, aborts in-flight requests, clears every registered cache.
//   invalidate(reason) permission revision changed. Bumps the epoch and clears registered caches,
//                      but keeps the session (requests are re-issued by the UI after the refresh).

export class StaleSessionError extends Error {
  constructor(reason = 'session-changed') {
    super('The session or permissions changed while this request was running; its response was discarded.');
    this.name = 'StaleSessionError';
    this.reason = reason;
  }
}

let epoch = 0;
const inflight = new Set();
const cacheClearers = new Set();
const listeners = new Set();

function runClearers(reason) {
  cacheClearers.forEach((clear) => { try { clear(reason); } catch { /* a broken cache must not block the others */ } });
}
function emit(kind, reason) {
  listeners.forEach((listener) => { try { listener({ kind, reason, epoch }); } catch { /* isolate listeners */ } });
  try { window.dispatchEvent(new CustomEvent(`st:session-${kind}`, { detail: { reason, epoch } })); } catch { /* non-DOM test env */ }
}

export const sessionScope = {
  epoch: () => epoch,
  isCurrent: (value) => value === epoch,
  assertCurrent(value) { if (value !== epoch) throw new StaleSessionError(); },

  /** Track an AbortController so reset() can cancel it. Returns an untrack function. */
  track(controller) {
    inflight.add(controller);
    return () => inflight.delete(controller);
  },

  /** Register a function that drops cached protected data. Returns an unregister function. */
  registerCache(clear) {
    cacheClearers.add(clear);
    return () => cacheClearers.delete(clear);
  },

  /** Subscribe to { kind: 'reset' | 'invalidate' } events. Returns an unsubscribe function. */
  subscribe(listener) {
    listeners.add(listener);
    return () => listeners.delete(listener);
  },

  reset(reason = 'logout') {
    epoch += 1;
    [...inflight].forEach((controller) => { try { controller.abort(new StaleSessionError(reason)); } catch { /* already aborted */ } });
    inflight.clear();
    runClearers(reason);
    emit('reset', reason);
  },

  invalidate(reason = 'permissions-changed') {
    epoch += 1;
    runClearers(reason);
    emit('invalidate', reason);
  },
};
