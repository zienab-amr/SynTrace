import { sessionScope } from './sessionScope.js';

// Keys written by earlier builds that held user-specific data on the device (conversation titles/pins). That data
// now lives on the server, so the old copies are deleted on start-up and on every logout / account change.
const LEGACY_KEYS = ['syntrace.chat.preferences.v1'];
const SESSION_KEYS = ['st-jw-active'];

export function purgeLegacyStorage({ includeSession = false } = {}) {
  try { LEGACY_KEYS.forEach((key) => window.localStorage.removeItem(key)); } catch { /* storage unavailable */ }
  if (includeSession) { try { SESSION_KEYS.forEach((key) => window.sessionStorage.removeItem(key)); } catch { /* storage unavailable */ } }
}

purgeLegacyStorage();
sessionScope.registerCache(() => purgeLegacyStorage({ includeSession: true }));
