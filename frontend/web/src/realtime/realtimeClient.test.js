import { beforeEach, describe, expect, it, vi } from 'vitest';
import { tokenStore } from '../services/tokenStore.js';
import { sessionScope } from '../lib/sessionScope.js';
import { __setConnectionFactoryForTests, onHubEvent, startRealtime, stopRealtime } from './realtimeClient.js';
import { HUB_EVENTS } from './hubContract.js';

function fakeConnection() {
  const handlers = new Map();
  const conn = {
    state: 'Disconnected', started: 0, stopped: 0, onCalls: [], reconnected: null,
    on: vi.fn((event, fn) => { conn.onCalls.push(event); handlers.set(event, fn); }),
    onreconnecting: vi.fn(), onclose: vi.fn(),
    onreconnected: vi.fn((fn) => { conn.reconnected = fn; }),
    start: vi.fn(async () => { conn.started += 1; conn.state = 'Connected'; }),
    stop: vi.fn(async () => { conn.stopped += 1; conn.state = 'Disconnected'; }),
    invoke: vi.fn(async () => {}),
    emit: (event, ...args) => handlers.get(event)?.(...args),
  };
  return conn;
}

describe('Notification SignalR session lifecycle', () => {
  let conn;
  beforeEach(async () => {
    await stopRealtime();
    tokenStore.setPair({ accessToken: 'old-access', refreshToken: 'refresh' });
    conn = fakeConnection();
    __setConnectionFactoryForTests(() => conn);
  });

  it('registers one listener for the actual notificationsChanged hub event', async () => {
    const a = vi.fn(); const b = vi.fn();
    const offA = onHubEvent(HUB_EVENTS.notificationsChanged, a);
    const offB = onHubEvent(HUB_EVENTS.notificationsChanged, b);
    await startRealtime();
    expect(conn.onCalls.filter((event) => event === 'notificationsChanged')).toHaveLength(1);
    conn.emit('notificationsChanged');
    expect(a).toHaveBeenCalledTimes(1);
    expect(b).toHaveBeenCalledTimes(1);
    offA(); offB();
  });

  it('starts once even when start is called repeatedly', async () => {
    await Promise.all([startRealtime(), startRealtime(), startRealtime()]);
    expect(conn.started).toBe(1);
  });

  it('disconnects on logout/reset and ignores events from the old session', async () => {
    const handler = vi.fn();
    const off = onHubEvent(HUB_EVENTS.notificationsChanged, handler);
    await startRealtime();
    sessionScope.reset('logout');
    await new Promise((resolve) => setTimeout(resolve, 0));
    expect(conn.stopped).toBeGreaterThan(0);
    conn.emit('notificationsChanged');
    expect(handler).not.toHaveBeenCalled();
    off();
  });

  it('restarts the connection after access-token refresh', async () => {
    await startRealtime();
    tokenStore.setPair({ accessToken: 'new-access', refreshToken: 'new-refresh' });
    window.dispatchEvent(new Event('st:token-refreshed'));
    await new Promise((resolve) => setTimeout(resolve, 0));
    expect(conn.stopped).toBeGreaterThan(0);
    expect(conn.started).toBe(2);
  });
});
