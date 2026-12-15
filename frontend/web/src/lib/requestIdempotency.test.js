import { describe, expect, it } from 'vitest';
import { clearStableRequestId, getStableRequestId } from './requestIdempotency.js';

describe('request idempotency helpers', () => {
  it('reuses one ID for the same mutation payload', () => {
    const store = new Map();
    let calls = 0;
    const makeId = () => `request-${++calls}`;
    const first = getStableRequestId(store, 'create-test-case', { title: 'A' }, makeId);
    const retry = getStableRequestId(store, 'create-test-case', { title: 'A' }, makeId);
    expect(retry.requestId).toBe(first.requestId);
    expect(calls).toBe(1);
  });

  it('creates a new ID for a different payload and clears completed attempts', () => {
    const store = new Map();
    let calls = 0;
    const makeId = () => `request-${++calls}`;
    const first = getStableRequestId(store, 'record-execution', { outcome: 'passed' }, makeId);
    const different = getStableRequestId(store, 'record-execution', { outcome: 'failed' }, makeId);
    expect(different.requestId).not.toBe(first.requestId);
    clearStableRequestId(store, first);
    expect(getStableRequestId(store, 'record-execution', { outcome: 'failed' }, makeId).requestId).toBe(different.requestId);
    expect(calls).toBe(2);
  });
});
