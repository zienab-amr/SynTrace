import './state-views.css';
import { classifyError, errorMessage } from '../../lib/errors.js';

/** Shared loading / empty / error / forbidden presentation so every module behaves the same way. */
export function LoadingState({ label = 'Loading…' }) {
  return <div className="st-state st-state--loading" role="status" aria-live="polite"><span className="st-state__spinner" aria-hidden="true"/><span>{label}</span></div>;
}

export function EmptyState({ title = 'Nothing here yet', message, action }) {
  return <div className="st-state st-state--empty"><strong>{title}</strong>{message && <p>{message}</p>}{action}</div>;
}

export function ForbiddenState({ title = 'Access restricted', message = 'Your account does not have permission to view this. If your role changed recently, refresh your permissions.', onRetry }) {
  return <div className="st-state st-state--forbidden" role="alert"><strong>{title}</strong><p>{message}</p>{onRetry && <button type="button" className="st-state__button" onClick={onRetry}>Re-check access</button>}</div>;
}

export function ErrorState({ error, message, onRetry }) {
  if (error && classifyError(error) === 'forbidden') return <ForbiddenState onRetry={onRetry}/>;
  return <div className="st-state st-state--error" role="alert"><strong>Something went wrong</strong><p>{message || errorMessage(error)}</p>{onRetry && <button type="button" className="st-state__button" onClick={onRetry}>Try again</button>}</div>;
}

/** Renders the right state for a { status, error, items } resource, otherwise children. */
export function ResourceBoundary({ status, error, isEmpty, emptyTitle, emptyMessage, onRetry, loadingLabel, children }) {
  if (status === 'idle' || status === 'loading') return <LoadingState label={loadingLabel}/>;
  if (status === 'forbidden') return <ForbiddenState onRetry={onRetry}/>;
  if (status === 'error') return <ErrorState error={typeof error === 'string' ? undefined : error} message={typeof error === 'string' ? error : undefined} onRetry={onRetry}/>;
  if (isEmpty) return <EmptyState title={emptyTitle} message={emptyMessage}/>;
  return children;
}
