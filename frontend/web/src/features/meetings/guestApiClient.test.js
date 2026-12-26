import { afterEach, describe, expect, it, vi } from 'vitest';
import { joinAsGuest, leaveAsGuest } from './guestApiClient.js';

const token = 'a'.repeat(64);

afterEach(() => vi.unstubAllGlobals());

describe('guest API response validation', () => {
  it('accepts the documented empty 204 response for leaving a guest meeting', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response(null, { status: 204 })));
    await expect(leaveAsGuest(token)).resolves.toBeNull();
  });

  it('does not accept an HTTP 200 HTML gateway page as a successful guest join', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => new Response('<html>ERR_NGROK_6024</html>', {
      status: 200,
      headers: { 'content-type': 'text/html' },
    })));

    await expect(joinAsGuest({
      invitationToken: token,
      guestSessionToken: token,
      displayName: 'Guest',
      transcriptionConsent: false,
    })).rejects.toMatchObject({
      status: 502,
      message: expect.stringContaining('HTML gateway page'),
    });
  });
});
