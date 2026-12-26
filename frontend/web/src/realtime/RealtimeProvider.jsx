import { useEffect, useRef } from 'react';
import { useAuth } from '../context/AuthContext.jsx';
import { usePermissions } from '../context/PermissionsContext.jsx';
import { startRealtime, stopRealtime, onHubEvent } from './realtimeClient.js';
import {
  startProjectStatusRealtime,
  stopProjectStatusRealtime,
  onProjectStatusEvent,
} from './projectStatusRealtimeClient.js';

/** Subscribe to a notifications-hub event for the lifetime of the component. */
export function useHubEvent(event, handler) {
  const latest = useRef(handler);
  useEffect(() => { latest.current = handler; });
  useEffect(() => onHubEvent(event, (...args) => latest.current?.(...args)), [event]);
}

/** Subscribe to a project-status-hub event for the lifetime of the component. */
export function useProjectStatusEvent(event, handler) {
  const latest = useRef(handler);
  useEffect(() => { latest.current = handler; });
  useEffect(() => onProjectStatusEvent(event, (...args) => latest.current?.(...args)), [event]);
}

/** Both authenticated hubs are opened only after the employee permission snapshot is verified. */
export default function RealtimeProvider({ children }) {
  const { status } = useAuth();
  const { ready } = usePermissions();

  useEffect(() => {
    if (status === 'authenticated' && ready) {
      startRealtime();
      startProjectStatusRealtime();
    } else {
      // Permission state can temporarily become unverified during refresh/revocation.
      // Fail closed: stop both authenticated hubs and discard old subscriptions.
      stopRealtime();
      stopProjectStatusRealtime({ clearWatches: true });
    }
  }, [status, ready]);

  useEffect(() => () => {
    stopRealtime();
    stopProjectStatusRealtime();
  }, []);

  return children;
}
