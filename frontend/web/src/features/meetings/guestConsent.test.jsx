// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';
import MeetingJoinPage from './MeetingJoinPage.jsx';
import { updateGuestConsent } from './guestApiClient.js';

vi.mock('../../components/common/ThemeToggle.jsx', () => ({ default: () => null }));
vi.mock('./guestLink.js', () => ({ consumeGuestInvitationToken: () => 'test-invitation' }));
vi.mock('./MeetingRoomPanel.jsx', () => ({ default: () => <div>connected</div> }));
vi.mock('./guestApiClient.js', () => ({
  createGuestSessionToken: () => 'ephemeral',
  joinAsGuest: async () => ({ participantId: 'guest', meetingId: 'room', transcriptionConsent: true,
    serverUrl: 'wss://example.invalid', participantToken: 'test' }),
  updateGuestConsent: vi.fn(),
}));

it('keeps the last acknowledged consent on failure, then supports withdrawal and reconsent', async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  const el = document.createElement('div');
  document.body.append(el);
  const root = createRoot(el);
  const click = selector => act(async () => el.querySelector(selector).click());
  try {
    await act(async () => root.render(<MeetingJoinPage/>));
    await act(async () => {
      const input = el.querySelector('input');
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, 'Guest');
      input.dispatchEvent(new Event('input', { bubbles: true }));
    });
    await click('input[type=radio]');
    await click('button[type=submit]');
    expect(el.textContent).toContain('consent granted');
    updateGuestConsent.mockResolvedValueOnce({ participantId: 'other', transcriptionConsent: false })
      .mockResolvedValueOnce({ participantId: 'guest', transcriptionConsent: false })
      .mockResolvedValueOnce({ participantId: 'guest', transcriptionConsent: true });
    await click('button');
    expect(el.textContent).toContain('not confirmed');
    expect(el.textContent).toContain('consent granted');
    await click('button');
    expect(el.textContent).toContain('consent declined');
    await click('button');
    expect(el.textContent).toContain('consent granted');
    expect(updateGuestConsent.mock.calls).toEqual([['ephemeral', false], ['ephemeral', false], ['ephemeral', true]]);
  } finally {
    await act(async () => root.unmount());
    vi.unstubAllGlobals();
    el.remove();
  }
});
