import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { authService } from '../services/authService.js';
import { tokenStore } from '../services/tokenStore.js';
import { identityFromToken, sameIdentity } from '../lib/jwt.js';
import { sessionScope } from '../lib/sessionScope.js';

const AuthContext = createContext(null);

export function AuthProvider({ children }) {
  const [state, setState] = useState({ status: 'loading', user: null }); // loading | authenticated | anonymous
  const identityRef = useRef(null);

  const rememberIdentity = useCallback(() => { identityRef.current = identityFromToken(tokenStore.get()); }, []);

  useEffect(() => {
    let alive = true;
    authService
      .restoreSession()
      .then((user) => {
        if (!alive) return;
        rememberIdentity();
        setState({ status: user ? 'authenticated' : 'anonymous', user });
      })
      .catch(() => alive && setState({ status: 'anonymous', user: null }));

    // The API client already cleared the tokens and reset the session scope (refresh rejected / session revoked).
    const onExpired = () => { identityRef.current = null; setState({ status: 'anonymous', user: null }); };

    // After every token refresh, make sure the account / organization did not change underneath the UI.
    const onRefreshed = () => {
      const next = identityFromToken(tokenStore.get());
      const previous = identityRef.current;
      if (previous && next && !sameIdentity(previous, next)) {
        identityRef.current = next;
        sessionScope.reset('account-switched');
        authService.restoreSession().then((user) => alive && setState({ status: user ? 'authenticated' : 'anonymous', user })).catch(() => alive && setState({ status: 'anonymous', user: null }));
      } else if (next) identityRef.current = next;
    };

    window.addEventListener('auth:expired', onExpired);
    window.addEventListener('st:token-refreshed', onRefreshed);
    return () => {
      alive = false;
      window.removeEventListener('auth:expired', onExpired);
      window.removeEventListener('st:token-refreshed', onRefreshed);
    };
  }, [rememberIdentity]);

  const login = useCallback(async (email, password) => {
    // A new sign-in always starts from a clean slate, even if a previous session was never closed properly.
    sessionScope.reset('login');
    const user = await authService.login(email, password);
    rememberIdentity();
    setState({ status: 'authenticated', user });
    return user;
  }, [rememberIdentity]);

  const updateProfile = useCallback(async (profile) => {
    if (state.status !== 'authenticated') throw new Error('Sign in before updating your profile.');
    const user = await authService.updateProfile(profile);
    setState((current) => current.status === 'authenticated' ? { ...current, user } : current);
    return user;
  }, [state.status]);

  const logout = useCallback(async () => {
    try { await authService.logout(); }
    finally {
      tokenStore.clear();
      identityRef.current = null;
      sessionScope.reset('logout'); // aborts in-flight requests, clears protected caches, disconnects realtime
      setState({ status: 'anonymous', user: null });
    }
  }, []);

  const value = useMemo(() => ({ ...state, login, logout, updateProfile }), [state, login, logout, updateProfile]);
  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth() {
  const context = useContext(AuthContext);
  if (!context) throw new Error('useAuth must be used inside <AuthProvider>');
  return context;
}
