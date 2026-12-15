/** Guest invitation tokens live only in the URL fragment and in component memory. */
export function consumeGuestInvitationToken(location = window.location, history = window.history) {
  const fragment = String(location.hash || '').replace(/^#/, '');
  const params = new URLSearchParams(fragment);
  const tokens = params.getAll('token');
  const token = tokens.length === 1 ? tokens[0] : '';
  // Strip both query and fragment before retaining the one-time token in component memory.
  // This also removes any accidentally supplied query-string token rather than leaving it in history.
  history.replaceState(history.state ?? null, '', location.pathname);
  return /^[a-f0-9]{64}$/i.test(token) ? token : '';
}

export function buildPublicGuestJoinUrl(invitationToken, origin = window.location.origin, basePath = import.meta.env.BASE_URL) {
  if (!/^[a-f0-9]{64}$/i.test(String(invitationToken || ''))) throw new Error('The invitation token is invalid.');
  const base = new URL(basePath || '/', origin);
  const target = new URL('meeting/join', base);
  target.hash = `token=${encodeURIComponent(invitationToken)}`;
  return target.toString();
}
