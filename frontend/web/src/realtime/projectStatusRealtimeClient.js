import { API_BASE_URL, NEEDS_NGROK_HEADER } from '../config/api.js';
import { tokenStore } from '../services/tokenStore.js';
import { sessionScope } from '../lib/sessionScope.js';

const HUB_PATH = '/hubs/project-status';
const RECONNECT_DELAYS = [0, 1000, 3000, 8000, 15000, 30000];
const handlers = new Map();
const attached = new Set();
const watchedProjects = new Set();
const watchedMeetings = new Set();
let connection = null;
let starting = null;
let epoch = -1;
let factory = null;
let shouldBeActive = false;

export const projectStatusRealtimeStatus = { value: 'disconnected' };
const setStatus = (value) => {
  projectStatusRealtimeStatus.value = value;
  if (typeof window !== 'undefined') {
    window.dispatchEvent(new CustomEvent('st:project-status-realtime-status', { detail: { status: value } }));
  }
};

export function __setProjectStatusConnectionFactoryForTests(fn) { factory = fn; }

async function buildConnection() {
  if (factory) return factory();
  const { HubConnectionBuilder, LogLevel, HttpTransportType } = await import('@microsoft/signalr');
  return new HubConnectionBuilder()
    .withUrl(`${API_BASE_URL}${HUB_PATH}`, {
      headers: NEEDS_NGROK_HEADER ? { 'ngrok-skip-browser-warning': 'true' } : {},
      accessTokenFactory: () => tokenStore.get() || '',
      transport: HttpTransportType.WebSockets | HttpTransportType.ServerSentEvents | HttpTransportType.LongPolling,
    })
    .withAutomaticReconnect({
      nextRetryDelayInMilliseconds: (ctx) => tokenStore.get()
        ? RECONNECT_DELAYS[Math.min(ctx.previousRetryCount, RECONNECT_DELAYS.length - 1)]
        : null,
    })
    .configureLogging(LogLevel.Warning)
    .build();
}

function attach(event) {
  if (!connection || attached.has(event)) return;
  attached.add(event);
  const capturedEpoch = epoch;
  connection.on(event, (...args) => {
    if (!sessionScope.isCurrent(capturedEpoch) || capturedEpoch !== epoch) return;
    handlers.get(event)?.forEach((fn) => { try { fn(...args); } catch { /* isolate subscribers */ } });
  });
}

async function subscribeAll() {
  if (!connection || connection.state !== 'Connected') return;
  for (const projectId of watchedProjects) {
    try { await connection.invoke('WatchProject', projectId); } catch { /* retry on next reconnect */ }
  }
  for (const meetingId of watchedMeetings) {
    try { await connection.invoke('WatchMeeting', meetingId); } catch { /* capability may have changed; caller refreshes */ }
  }
}

async function teardown({ clearWatches = false } = {}) {
  const current = connection;
  connection = null;
  starting = null;
  epoch = -1;
  attached.clear();
  if (clearWatches) {
    watchedProjects.clear();
    watchedMeetings.clear();
  }
  setStatus('disconnected');
  if (current) { try { await current.stop(); } catch { /* already stopped */ } }
}

export async function startProjectStatusRealtime() {
  if (!tokenStore.get()) return null;
  shouldBeActive = true;
  if (starting && epoch === sessionScope.epoch()) return starting;
  if (connection && epoch === sessionScope.epoch() && connection.state !== 'Disconnected') return connection;
  if (connection || starting) await teardown();
  epoch = sessionScope.epoch();
  const capturedEpoch = epoch;
  starting = (async () => {
    const built = await buildConnection();
    if (capturedEpoch !== sessionScope.epoch()) { try { await built.stop(); } catch { /* stale */ } return null; }
    connection = built;
    handlers.forEach((_, event) => attach(event));
    built.onreconnecting(() => setStatus('reconnecting'));
    built.onreconnected(async () => {
      if (capturedEpoch !== sessionScope.epoch()) return;
      setStatus('connected');
      await subscribeAll();
      window.dispatchEvent(new Event('st:project-status-reconnected'));
    });
    built.onclose(() => { if (connection === built) setStatus('disconnected'); });
    setStatus('connecting');
    await built.start();
    if (capturedEpoch !== sessionScope.epoch()) { await teardown(); return null; }
    setStatus('connected');
    await subscribeAll();
    window.dispatchEvent(new Event('st:project-status-reconnected'));
    return built;
  })().catch(() => {
    if (epoch === capturedEpoch) {
      connection = null;
      starting = null;
      attached.clear();
      setStatus('disconnected');
    }
    return null;
  });
  return starting;
}

export async function stopProjectStatusRealtime({ clearWatches = false } = {}) {
  shouldBeActive = false;
  return teardown({ clearWatches });
}

export function onProjectStatusEvent(event, fn) {
  if (!handlers.has(event)) handlers.set(event, new Set());
  handlers.get(event).add(fn);
  attach(event);
  return () => {
    const set = handlers.get(event);
    set?.delete(fn);
    if (set && set.size === 0) handlers.delete(event);
  };
}

export async function watchProject(projectId) {
  if (!projectId) return;
  const value = String(projectId);
  const alreadyConnected = connection?.state === 'Connected' && epoch === sessionScope.epoch();
  watchedProjects.add(value);
  if (alreadyConnected) {
    try { await connection.invoke('WatchProject', value); } catch { /* retried on reconnect */ }
  } else await startProjectStatusRealtime(); // start() replays the complete watch set once connected
}

export async function unwatchProject(projectId) {
  if (!projectId) return;
  watchedProjects.delete(String(projectId));
  if (connection?.state === 'Connected') {
    try { await connection.invoke('UnwatchProject', String(projectId)); } catch { /* server drops it on disconnect */ }
  }
}

export async function watchMeeting(meetingId) {
  if (!meetingId) return;
  const value = String(meetingId);
  const alreadyConnected = connection?.state === 'Connected' && epoch === sessionScope.epoch();
  watchedMeetings.add(value);
  if (alreadyConnected) {
    try { await connection.invoke('WatchMeeting', value); } catch { /* permission/capability refresh handles denial */ }
  } else await startProjectStatusRealtime(); // start() replays the complete watch set once connected
}

export async function unwatchMeeting(meetingId) {
  if (!meetingId) return;
  watchedMeetings.delete(String(meetingId));
  if (connection?.state === 'Connected') {
    try { await connection.invoke('UnwatchMeeting', String(meetingId)); } catch { /* server drops it on disconnect */ }
  }
}

sessionScope.subscribe(({ kind }) => {
  if (kind === 'reset') {
    shouldBeActive = false;
    teardown({ clearWatches: true });
  }
});

if (typeof window !== 'undefined') {
  window.addEventListener('st:token-refreshed', async () => {
    if (!tokenStore.get() || !shouldBeActive) return;
    // The hub is intentionally connected for assistant completion hints even when no
    // project/meeting is currently watched. Reconnect that active session too.
    await teardown(); // preserve watch sets; reconnect with the refreshed token
    startProjectStatusRealtime();
  });
}
