/**
 * Retain a request ID in component memory for an exact mutation payload.
 * A timeout/ambiguous response can then be retried with the same ID and body.
 * Successful or known-conflict attempts should be explicitly cleared by the caller.
 */
export function getStableRequestId(store, scope, payload, createId) {
  if (!(store instanceof Map) || typeof createId !== 'function') {
    throw new TypeError('A Map and secure request ID factory are required.');
  }
  const key = `${String(scope)}:${JSON.stringify(payload)}`;
  if (!store.has(key)) store.set(key, createId());
  return { key, requestId: store.get(key) };
}

export function clearStableRequestId(store, entry) {
  if (store instanceof Map && entry?.key) store.delete(entry.key);
}
