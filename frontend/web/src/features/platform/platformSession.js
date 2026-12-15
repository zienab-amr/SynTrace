// Platform Administration session: COMPLETELY separate from the employee session.
//  * its own token holder, in memory only (never localStorage/sessionStorage, never shared with tokenStore);
//  * no refresh token: when it expires or the page reloads the operator signs in again (+MFA);
//  * no MFA secret, recovery code or password is ever stored: they live only in component state while typing.
let accessToken = null;
let epoch = 0;
const listeners = new Set();
const notify = () => listeners.forEach((fn) => fn());

export const platformSession = {
  token: () => accessToken,
  epoch: () => epoch,
  isActive: () => Boolean(accessToken),
  set(token) { accessToken = typeof token === 'string' && token ? token : null; epoch += 1; notify(); },
  clear() { accessToken = null; epoch += 1; notify(); },
  subscribe(fn) { listeners.add(fn); return () => listeners.delete(fn); },
};
