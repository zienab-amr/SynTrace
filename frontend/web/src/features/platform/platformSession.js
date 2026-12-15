// Platform Administration uses a backend-owned Secure + HttpOnly cookie.
// The browser keeps only an in-memory "validated" flag; it never reads the cookie or stores a platform token.
let active = false;
let epoch = 0;
const listeners = new Set();
const notify = () => listeners.forEach((fn) => fn());

export const platformSession = {
  token: () => null,
  epoch: () => epoch,
  isActive: () => active,
  set: () => { active = true; epoch += 1; notify(); },
  clear: () => { active = false; epoch += 1; notify(); },
  subscribe(fn) { listeners.add(fn); return () => listeners.delete(fn); },
};
