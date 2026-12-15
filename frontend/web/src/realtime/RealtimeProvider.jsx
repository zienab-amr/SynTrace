import { useEffect, useRef } from 'react';
import { useAuth } from '../context/AuthContext.jsx';
import { usePermissions } from '../context/PermissionsContext.jsx';
import { startRealtime, stopRealtime, onHubEvent } from './realtimeClient.js';

/** Hook: subscribe to a hub event for the lifetime of the component. The handler may change between renders. */
export function useHubEvent(event, handler) {
  const latest = useRef(handler);
  useEffect(() => { latest.current = handler; });
  // One subscription per mounted component, regardless of how often the handler identity changes.
  useEffect(() => onHubEvent(event, (...args) => latest.current?.(...args)), [event]);
}

/** Opens the hub once the user is authenticated AND the permission snapshot verified; closes it on logout. */
export default function RealtimeProvider({ children }) {
  const { status } = useAuth();
  const { ready } = usePermissions();
  useEffect(() => {
    if (status === 'authenticated' && ready) startRealtime();
    else if (status !== 'authenticated') stopRealtime();
  }, [status, ready]);
  useEffect(() => () => { stopRealtime(); }, []);
  return children;
}
