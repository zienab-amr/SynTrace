import { describe, expect, it, vi } from 'vitest';
import { sessionScope, StaleSessionError } from './sessionScope.js';

describe('sessionScope', () => {
  it('reset bumps the epoch, aborts tracked requests and clears caches', () => {
    const controller = new AbortController();
    sessionScope.track(controller);
    const clear = vi.fn();
    const off = sessionScope.registerCache(clear);
    const before = sessionScope.epoch();
    sessionScope.reset('logout');
    expect(sessionScope.epoch()).toBe(before + 1);
    expect(controller.signal.aborted).toBe(true);
    expect(controller.signal.reason).toBeInstanceOf(StaleSessionError);
    expect(clear).toHaveBeenCalledWith('logout');
    off();
  });

  it('invalidate clears caches but does not abort requests', () => {
    const controller = new AbortController();
    sessionScope.track(controller);
    const clear = vi.fn();
    const off = sessionScope.registerCache(clear);
    sessionScope.invalidate('permissions-changed');
    expect(clear).toHaveBeenCalledWith('permissions-changed');
    expect(controller.signal.aborted).toBe(false);
    off();
  });

  it('a throwing cache clearer does not block the others', () => {
    const ok = vi.fn();
    const offBad = sessionScope.registerCache(() => { throw new Error('boom'); });
    const offOk = sessionScope.registerCache(ok);
    sessionScope.reset('x');
    expect(ok).toHaveBeenCalled();
    offBad(); offOk();
  });
});
