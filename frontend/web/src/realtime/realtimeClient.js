import { API_BASE_URL, NEEDS_NGROK_HEADER } from '../config/api.js';
import { tokenStore } from '../services/tokenStore.js';
import { sessionScope } from '../lib/sessionScope.js';
import { HUB_PATH } from './hubContract.js';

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
      headers: NEEDS_NGROK_HEADER ? { 'ngrok-skip-browser-warning': 'true' } : {},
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

async function teardown() {
  const current = connection;
  connection = null; starting = null; attached.clear(); connectionEpoch = -1;
  setStatus('disconnected');
  if (current) { try { await current.stop(); } catch { /* already stopped */ } }
}

export async function startRealtime() {
  if (!tokenStore.get()) return null;
  // Reuse only an in-flight or live connection for this session; a terminally disconnected hub must be rebuilt.
  if (starting && connectionEpoch === sessionScope.epoch()) return starting;
  if (connection && connectionEpoch === sessionScope.epoch() && connection.state !== 'Disconnected') return connection;
  if (connection || starting) await teardown();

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
      window.dispatchEvent(new CustomEvent('st:realtime-reconnected'));
    });
    built.onclose(() => { if (connection === built) setStatus('disconnected'); });
    setStatus('connecting');
    await built.start();
    if (epoch !== sessionScope.epoch()) { await teardown(); return null; }
    setStatus('connected');
    window.dispatchEvent(new CustomEvent('st:realtime-reconnected'));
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


// Lifecycle bindings -------------------------------------------------------------------------------------------
// Logout, session revocation, account switching: drop the notification hub connection.
sessionScope.subscribe(({ kind }) => { if (kind === 'reset') teardown(); });

// Refresh the connection immediately so the old access-token session is not reused.
if (typeof window !== 'undefined') {
  window.addEventListener('st:token-refreshed', async () => {
    if (!tokenStore.get()) return;
    if (connection || starting) await teardown();
    if (tokenStore.get()) startRealtime();
  });
}
