import { StaleSessionError } from './sessionScope.js';

/** Maps any thrown value to a stable, UI-friendly classification. Never leaks stack traces or raw payloads. */
export function classifyError(error) {
  if (error instanceof StaleSessionError || error?.name === 'StaleSessionError') return 'stale';
  if (error?.name === 'AbortError') return 'aborted';
  if (error?.name === 'TimeoutError') return 'timeout';
  const status = error?.status;
  if (status === 401) return 'unauthenticated';
  if (status === 403) return 'forbidden';
  if (status === 404) return 'notFound';
  if (status === 409) return 'conflict';
  if (status === 412 || status === 428) return 'conflict';
  if (status === 422 || status === 400) return 'invalid';
  if (status === 429) return 'rateLimited';
  if (status >= 500) return 'server';
  if (error?.name === 'TypeError') return 'network';
  return 'unknown';
}

const DEFAULTS = {
  unauthenticated: 'Your session has ended. Please sign in again.',
  forbidden: 'You do not have permission to do this. Your permissions may have changed.',
  notFound: 'This item was not found, or it is outside what your account can access.',
  conflict: 'This item changed on the server. It was reloaded; review it and try again.',
  invalid: 'The request was not accepted. Check the values and try again.',
  rateLimited: 'Too many requests. Please wait a moment and try again.',
  server: 'The service is temporarily unavailable. Nothing was retried automatically.',
  timeout: 'The server did not respond in time.',
  network: 'Could not reach the SynTrace API.',
  unknown: 'The request could not be completed.',
};

/** A message that is safe to show: server `detail`/`message` text (rendered as text, never HTML) or a default. */
export function errorMessage(error, fallback) {
  const kind = classifyError(error);
  const data = error?.data;
  const fromServer = [data?.detail, data?.message, data?.title].find((value) => typeof value === 'string' && value.trim());
  if (fromServer && kind !== 'server' && kind !== 'network') return fromServer.slice(0, 400);
  return fallback || DEFAULTS[kind] || DEFAULTS.unknown;
}

/** True when the failure should be ignored silently (the user moved on / the session changed). */
export const isSilentError = (error) => ['stale', 'aborted'].includes(classifyError(error));
