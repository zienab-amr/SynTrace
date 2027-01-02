import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { describe, expect, it, vi } from 'vitest';
import MeetingJoinPage from './MeetingJoinPage.jsx';

vi.mock('../../components/common/ThemeToggle.jsx', () => ({ default: () => null }));
vi.mock('./MeetingRoomPanel.jsx', () => ({ default: ({ joinDetails, onRenew, onLeave }) => <section>
  <p>Guest media: {joinDetails.participantToken}</p>
  <button type="button" onClick={onRenew}>Renew media</button><button type="button" onClick={onLeave}>Leave meeting</button>
</section> }));

describe('guest join, renewal and leave HTTP contracts', () => {
  it('reuses the in-memory guest session after a failed join, renews credentials without a second invitation, and withdraws consent', async () => {
    globalThis.IS_REACT_ACT_ENVIRONMENT = true;
    const invitation = 'a'.repeat(64);
    const original = window.location.pathname;
    window.history.replaceState({}, '', '/meeting/join#token=' + invitation);
    const details = { meetingId: 'room', participantId: 'guest', participantIdentity: 'guest-g', displayName: 'Guest', serverUrl: 'wss://media.example.test', transcriptionConsent: true };
    const response = data => new Response(JSON.stringify(data), { headers: { 'content-type': 'application/json' } });
    let joins = 0;
    const fetch = vi.fn(async (path) => {
      if (path.endsWith('/join')) {
        joins++;
        if (joins === 1) return new Response(JSON.stringify({ detail: 'The host has not started the meeting.' }), { status: 409, headers: { 'content-type':'application/json' } });
        return response({ ...details, participantToken: 'token-' + joins });
      }
      if (path.endsWith('/consent')) return response({ transcriptionConsent:false });
      return new Response(null, { status: 204 });
    });
    vi.stubGlobal('fetch', fetch);
    const container = document.createElement('div'); document.body.append(container);
    const root = createRoot(container);
    const render = async fn => act(async () => await fn());
    const click = async text => render(() => [...container.querySelectorAll('button')].find(button => button.textContent === text).click());
    try {
      await render(() => root.render(<MeetingJoinPage/>));
      expect(window.location.hash).toBe('');
      await render(() => {
        const input = container.querySelector('input[autocomplete="name"]');
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, 'Guest');
        input.dispatchEvent(new Event('input', { bubbles: true }));
        container.querySelector('input[type=radio]').click();
      });
      await click('Continue to meeting');
      expect(container.textContent).toContain('The host has not started the meeting.');
      await click('Continue to meeting');
      const [first, second] = fetch.mock.calls.map(([,options]) => JSON.parse(options.body));
      expect(first.guestSessionToken).toMatch(/^[a-f0-9]{64}$/);
      expect(first.guestSessionToken).toBe(second.guestSessionToken);
      expect(first.guestSessionToken).not.toBe(invitation);
      expect(fetch.mock.calls[0][1].credentials).toBe('omit');
      expect(fetch.mock.calls[0][1].headers.Authorization).toBeUndefined();
      await click('Renew media');
      expect(JSON.parse(fetch.mock.calls[2][1].body)).toEqual({ guestSessionToken: first.guestSessionToken });
      expect(container.textContent).toContain('token-3');
      await click('Withdraw transcription consent');
      expect(JSON.parse(fetch.mock.calls[3][1].body)).toEqual({ guestSessionToken: first.guestSessionToken, transcriptionConsent: false });
      await click('Leave meeting');
      expect(JSON.parse(fetch.mock.calls[4][1].body)).toEqual({ guestSessionToken: first.guestSessionToken });
      expect(container.textContent).toContain('You have left the meeting');
    } finally {
      await render(() => root.unmount()); container.remove();
      window.history.replaceState({}, '', original);
      vi.unstubAllGlobals(); delete globalThis.IS_REACT_ACT_ENVIRONMENT;
    }
  });
});
