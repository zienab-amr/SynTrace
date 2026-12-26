import { describe, expect, it, vi } from 'vitest';
import { consumeGuestInvitationToken } from './guestLink.js';

const validToken = 'a'.repeat(64);

describe('guest invitation fragment handling', () => {
  it('accepts one token from the fragment and removes query and fragment from history', () => {
    const location = { pathname: '/web/meeting/join', search: '?token=bad', hash: `#token=${validToken}` };
    const history = { state: { route: 'guest' }, replaceState: vi.fn() };
    expect(consumeGuestInvitationToken(location, history)).toBe(validToken);
    expect(history.replaceState).toHaveBeenCalledWith({ route: 'guest' }, '', '/web/meeting/join');
  });

  it('rejects duplicate token values and still strips the URL', () => {
    const location = { pathname: '/meeting/join', search: '?ignored=1', hash: `#token=${validToken}&token=${validToken}` };
    const history = { state: null, replaceState: vi.fn() };
    expect(consumeGuestInvitationToken(location, history)).toBe('');
    expect(history.replaceState).toHaveBeenCalledWith(null, '', '/meeting/join');
  });
});
