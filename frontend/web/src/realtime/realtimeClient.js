import { API_BASE_URL } from '../config/api.js';
import { tokenStore } from '../services/tokenStore.js';
import { sessionScope } from '../lib/sessionScope.js';
import { HUB_EVENTS, HUB_METHODS, HUB_PATH } from './hubContract.js';

// SignalR session lifecycle.
//   * ONE connection per signed-in session (singleton). start() is idempotent and single-flight.
//   * Every handler is wrapped with the epoch it was registered in: after logout / account switch / permission
//     invalidation an old connection can never deliver an event to the new session.
//   * ONE underlying connection.on() per event name, fan-out through our own Set: remounting a component can never
//     create duplicate listeners.
//   * reconnect uses accessTokenFactory, so it always presents the latest refreshed access token.
//   * after a reconnect the WatchProject groups are re-subscribed and `st:realtime-reconnected` is emitted so the
//     notification inbox and assistant history can refresh what they missed while offline.

const RECONNECT_DELAYS = [0, 1000, 3000, 8000, 15000, 30000];

let connection = null;
let starting = null;
let connectionEpoch = -1;
const handlers = new Map(); // event -> Set<fn>
const attached = new Set();  // events already wired onto the current connection
const watchedProjects = new Set();
let factory = null; // test seam

export const realtimeStatus = { value: 'disconnected' };
const setStatus = (value) => {
  realtimeStatus.value = value;
  try { window.dispatchEvent(new CustomEvent('st:realtime-status', { detail: { status: value } })); } catch { /* non-DOM */ }
};

export function __setConnectionFactoryForTests(fn) { factory = fn; }

async function buildConnection() {
  if (factory) return factory();
  const { HubConnectionBuilder, LogLevel, HttpTransportType } = await import('@microsoft/signalr');
  return new HubConnectionBuilder()
    .withUrl(`${API_BASE_URL}${HUB_PATH}`, {
      accessTokenFactory: () => tokenStore.get() || '',
      // WebSockets cannot send an Authorization header, SignalR sends the token as access_token for them and for SSE.
      transport: HttpTransportType.WebSockets | HttpTransportType.ServerSentEvents | HttpTransportType.LongPolling,
    })
    .withAutomaticReconnect({ nextRetryDelayInMilliseconds: (ctx) => (tokenStore.get() ? RECONNECT_DELAYS[Math.min(ctx.previousRetryCount, RECONNECT_DELAYS.length - 1)] : null) })
    .configureLogging(LogLevel.Warning)
    .build();
}

function attach(event) {
  if (!connection || attached.has(event)) return;
  attached.add(event);
  const epoch = connectionEpoch;
  connection.on(event, (...args) => {
    if (!sessionScope.isCurrent(epoch) || epoch !== connectionEpoch) return; // old-session connection: ignore
    handlers.get(event)?.forEach((fn) => { try { fn(...args); } catch { /* one bad listener must not break the others */ } });
  });
}

async function resubscribeWatches() {
  for (const projectId of watchedProjects) {
    try { await connection.invoke(HUB_METHODS.watchProject, projectId); } catch { /* retried on next reconnect */ }
  }
}

async function teardown() {
  const current = connection;
  connection = null; starting = null; attached.clear(); connectionEpoch = -1;
  setStatus('disconnected');
  if (current) { try { await current.stop(); } catch { /* already stopped */ } }
}

export async function startRealtime() {
  if (!tokenStore.get()) return null;
  // Single-flight: a start already running (or finished) for THIS session is reused, never duplicated.
  if ((starting || connection) && connectionEpoch === sessionScope.epoch()) return starting || connection;
  if (connection || starting) await teardown(); // belongs to an older session

  connectionEpoch = sessionScope.epoch();
  const epoch = connectionEpoch;
  starting = (async () => {
    const built = await buildConnection();
    if (epoch !== sessionScope.epoch()) { try { await built.stop(); } catch { /* noop */ } return null; }
    connection = built;
    handlers.forEach((_, event) => attach(event));
    built.onreconnecting(() => setStatus('reconnecting'));
    built.onreconnected(async () => {
      if (epoch !== sessionScope.epoch()) return;
      setStatus('connected');
      await resubscribeWatches();
      window.dispatchEvent(new CustomEvent('st:realtime-reconnected'));
    });
    built.onclose(() => { if (connection === built) setStatus('disconnected'); });
    setStatus('connecting');
    await built.start();
    if (epoch !== sessionScope.epoch()) { await teardown(); return null; }
    setStatus('connected');
    await resubscribeWatches();
    return built;
  })().catch(() => { if (connectionEpoch === epoch) { connection = null; starting = null; attached.clear(); setStatus('disconnected'); } return null; });
  return starting;
}

export const stopRealtime = () => teardown();

/** Subscribe to a hub event. Returns an unsubscribe function. Safe to call before the connection exists. */
export function onHubEvent(event, fn) {
  if (!handlers.has(event)) handlers.set(event, new Set());
  handlers.get(event).add(fn);
  attach(event);
  return () => {
    const set = handlers.get(event);
    set?.delete(fn);
    if (set && set.size === 0) handlers.delete(event); // the connection-level listener stays attached but fans out to nobody
  };
}

export async function watchProject(projectId) {
  if (!projectId) return;
  watchedProjects.add(String(projectId));
  if (connection?.state === 'Connected') { try { await connection.invoke(HUB_METHODS.watchProject, String(projectId)); } catch { /* re-sent after reconnect */ } }
}
export async function unwatchProject(projectId) {
  watchedProjects.delete(String(projectId));
  if (connection?.state === 'Connected') { try { await connection.invoke(HUB_METHODS.unwatchProject, String(projectId)); } catch { /* group is dropped on disconnect anyway */ } }
}

// Lifecycle bindings -------------------------------------------------------------------------------------------
// Logout, session revocation, account switching: drop the connection and every watched group.
sessionScope.subscribe(({ kind }) => { if (kind === 'reset') { watchedProjects.clear(); teardown(); } });

// Server tells us the session is gone: end it locally exactly like an expired refresh token.
onHubEvent(HUB_EVENTS.sessionRevoked, () => {
  tokenStore.clear();
  sessionScope.reset('session-revoked');
  window.dispatchEvent(new Event('auth:expired'));
});
// Role / permission changes: re-verify the effective permissions (PermissionsContext listens).
onHubEvent(HUB_EVENTS.authorizationChanged, () => window.dispatchEvent(new Event('st:authorization-event')));

// A refreshed token after a dropped connection: bring the hub back with the new token.
if (typeof window !== 'undefined') {
  window.addEventListener('st:token-refreshed', () => { if (!connection && tokenStore.get()) startRealtime(); });
}
