import { beforeEach, describe, expect, it, vi } from 'vitest';
import { tokenStore } from '../services/tokenStore.js';
import { sessionScope } from '../lib/sessionScope.js';
import { __setConnectionFactoryForTests, onHubEvent, startRealtime, stopRealtime, watchProject } from './realtimeClient.js';
import { HUB_EVENTS } from './hubContract.js';

function fakeConnection() {
  const handlers = new Map();
  const conn = {
    state: 'Disconnected', started: 0, stopped: 0, invoked: [], onCalls: [], reconnected: null,
    on: vi.fn((event, fn) => { conn.onCalls.push(event); handlers.set(event, fn); }),
    onreconnecting: vi.fn(), onclose: vi.fn(),
    onreconnected: vi.fn((fn) => { conn.reconnected = fn; }),
    start: vi.fn(async () => { conn.started += 1; conn.state = 'Connected'; }),
    stop: vi.fn(async () => { conn.stopped += 1; conn.state = 'Disconnected'; }),
    invoke: vi.fn(async (...args) => { conn.invoked.push(args); }),
    emit: (event, ...args) => handlers.get(event)?.(...args),
  };
  return conn;
}

describe('SignalR session lifecycle', () => {
  let conn;
  beforeEach(async () => {
    await stopRealtime();
    tokenStore.setPair({ accessToken: 'a', refreshToken: 'r' });
    conn = fakeConnection();
    __setConnectionFactoryForTests(() => conn);
  });

  it('registers one connection-level listener per event, however many components subscribe', async () => {
    const a = vi.fn(); const b = vi.fn();
    const offA = onHubEvent(HUB_EVENTS.notificationCreated, a);
    const offB = onHubEvent(HUB_EVENTS.notificationCreated, b);
    await startRealtime();
    expect(conn.onCalls.filter((e) => e === HUB_EVENTS.notificationCreated)).toHaveLength(1);
    conn.emit(HUB_EVENTS.notificationCreated, { id: 1 });
    expect(a).toHaveBeenCalledTimes(1); expect(b).toHaveBeenCalledTimes(1);
    offA();
    conn.emit(HUB_EVENTS.notificationCreated, { id: 2 });
    expect(a).toHaveBeenCalledTimes(1); expect(b).toHaveBeenCalledTimes(2);
    offB();
  });

  it('starts once even when start is called repeatedly', async () => {
    await Promise.all([startRealtime(), startRealtime(), startRealtime()]);
    expect(conn.started).toBe(1);
  });

  it('disconnects on logout/reset and ignores events from the old session', async () => {
    const handler = vi.fn();
    const off = onHubEvent(HUB_EVENTS.projectChanged, handler);
    await startRealtime();
    sessionScope.reset('logout');
    await new Promise((r) => setTimeout(r, 0));
    expect(conn.stopped).toBeGreaterThan(0);
    conn.emit(HUB_EVENTS.projectChanged, { secret: 1 });
    expect(handler).not.toHaveBeenCalled();
    off();
  });

  it('re-subscribes WatchProject after reconnect and announces it', async () => {
    await startRealtime();
    await watchProject('p1');
    conn.invoked.length = 0;
    const announced = vi.fn();
    window.addEventListener('st:realtime-reconnected', announced);
    await conn.reconnected();
    expect(conn.invoked).toContainEqual(['WatchProject', 'p1']);
    expect(announced).toHaveBeenCalled();
    window.removeEventListener('st:realtime-reconnected', announced);
  });

  it('a server session-revoked event ends the local session', async () => {
    const expired = vi.fn();
    window.addEventListener('auth:expired', expired);
    await startRealtime();
    conn.emit(HUB_EVENTS.sessionRevoked);
    expect(expired).toHaveBeenCalled();
    expect(tokenStore.get()).toBeNull();
    window.removeEventListener('auth:expired', expired);
  });

  it('authorization events request a permission refresh', async () => {
    const refresh = vi.fn();
    window.addEventListener('st:authorization-event', refresh);
    await startRealtime();
    conn.emit(HUB_EVENTS.authorizationChanged);
    expect(refresh).toHaveBeenCalled();
    window.removeEventListener('st:authorization-event', refresh);
  });
});
