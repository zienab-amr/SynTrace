import { API_BASE_URL, NEEDS_NGROK_HEADER } from '../../config/api.js';

export class GuestApiError extends Error {
  constructor(status, data) {
    super(data?.detail || data?.message || data?.title || `Guest request failed (${status})`);
    this.name = 'GuestApiError';
    this.status = status;
    this.data = data;
  }
}

async function guestRequest(path, { method = 'POST', body, timeoutMs = 20000 } = {}) {
  const controller = new AbortController();
  const timeout = window.setTimeout(() => controller.abort(), timeoutMs);
  const headers = { Accept: 'application/json', 'Content-Type': 'application/json', 'X-Requested-With': 'XMLHttpRequest' };
  if (NEEDS_NGROK_HEADER) headers['ngrok-skip-browser-warning'] = 'true';
  try {
    const response = await fetch(`${API_BASE_URL}${path}`, {
      method,
      headers,
      body: JSON.stringify(body),
      credentials: 'omit',
      cache: 'no-store',
      redirect: 'error',
      referrerPolicy: 'no-referrer',
      signal: controller.signal,
    });
    if (response.status === 204) return null;
    const contentType = response.headers.get('content-type') || '';
    if (!contentType.toLowerCase().includes('json')) {
      const bodyText = await response.text().catch(() => '');
      const isHtml = /text\/html|application\/xhtml\+xml/i.test(contentType)
        || /^\s*(?:<!doctype\s+html|<html[\s>])/i.test(bodyText.slice(0, 500));
      throw new GuestApiError(response.status >= 400 ? response.status : 502, {
        message: isHtml
          ? 'The guest API returned an HTML gateway page instead of JSON. Check the API origin and ngrok gateway configuration.'
          : 'The guest API returned an unexpected response format.',
      });
    }
    const data = await response.json().catch(() => { throw new GuestApiError(response.status >= 400 ? response.status : 502, { message: 'The guest API returned invalid JSON.' }); });
    if (!response.ok) throw new GuestApiError(response.status, data);
    return data;
  } catch (error) {
    if (error instanceof GuestApiError) throw error;
    if (controller.signal.aborted) throw new Error('Guest request timed out. You can retry using the same in-memory guest session.');
    throw new Error('Guest service could not be reached. Check the connection and try again.');
  } finally {
    window.clearTimeout(timeout);
  }
}

export function createGuestSessionToken() {
  if (!globalThis.crypto?.getRandomValues) throw new Error('Secure guest-session generation is unavailable in this browser.');
  return Array.from(globalThis.crypto.getRandomValues(new Uint8Array(32)), (byte) => byte.toString(16).padStart(2, '0')).join('');
}
const validSessionToken = (value) => /^[a-f0-9]{64}$/i.test(String(value || ''));
export const joinAsGuest = ({ invitationToken, guestSessionToken, displayName, transcriptionConsent }) => {
  if (!/^[a-f0-9]{64}$/i.test(String(invitationToken || '')) || !validSessionToken(guestSessionToken)) throw new Error('The invitation or guest session token is invalid.');
  if (!String(displayName || '').trim() || String(displayName).trim().length > 100) throw new Error('Enter a display name (maximum 100 characters).');
  if (transcriptionConsent !== true && transcriptionConsent !== false) throw new Error('Choose transcription consent explicitly.');
  return guestRequest('/api/meeting-guests/join', { body: { invitationToken, guestSessionToken, displayName: String(displayName).trim(), transcriptionConsent } });
};
export const reconnectGuest = (guestSessionToken) => {
  if (!validSessionToken(guestSessionToken)) throw new Error('The in-memory guest session is no longer available.');
  return guestRequest('/api/meeting-guests/join', { body: { guestSessionToken } });
};
export const updateGuestConsent = (guestSessionToken, transcriptionConsent) => {
  if (!validSessionToken(guestSessionToken) || (transcriptionConsent !== true && transcriptionConsent !== false)) throw new Error('A valid guest session and explicit consent choice are required.');
  return guestRequest('/api/meeting-guests/consent', { method: 'PUT', body: { guestSessionToken, transcriptionConsent } });
};
export const leaveAsGuest = (guestSessionToken) => {
  if (!validSessionToken(guestSessionToken)) throw new Error('The in-memory guest session is no longer available.');
  return guestRequest('/api/meeting-guests/leave', { body: { guestSessionToken } });
};
