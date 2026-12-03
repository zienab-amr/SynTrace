import { useCallback, useEffect, useState } from 'react';
import { getAuditPage } from '../../../../services/permissionsService.js';
import '../Roles/permissions-pages.css';

const read = (value, ...keys) => keys.map((key) => value?.[key]).find((item) => item !== undefined && item !== null);
const errorText = (error, fallback) => error?.data?.detail || error?.data?.message || error?.data?.title || error?.message || fallback;
const humanize = (value) => String(value || '').replace(/[._]/g, ' ').replace(/([a-z])([A-Z])/g, '$1 $2').trim() || '—';
const formatWhen = (value) => { const date = value ? new Date(value) : null; return date && !Number.isNaN(date.getTime()) ? date.toLocaleString('en-US', { month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit' }) : '—'; };

// Company audit history (GET /api/audit). targetType / targetId / details are nullable: older records do not carry them.
export default function AuditPage({ employees = [], roles = [] }) {
  const [state, setState] = useState({ loading: true, loadingMore: false, error: '', items: [], next: null });
  const [filter, setFilter] = useState('');

  const load = useCallback(async (beforeId = null) => {
    setState((current) => ({ ...current, loading: beforeId === null, loadingMore: beforeId !== null, error: '' }));
    try {
      const page = await getAuditPage({ beforeId, limit: 30 });
      setState((current) => ({ loading: false, loadingMore: false, error: '', items: beforeId === null ? page.items : [...current.items, ...page.items], next: page.nextBeforeId }));
    } catch (error) {
      setState((current) => ({ ...current, loading: false, loadingMore: false, error: error?.status === 403 ? 'You do not have permission to read the audit log.' : errorText(error, 'The audit log could not be loaded.') }));
    }
  }, []);
  useEffect(() => { load(null); }, [load]);

  const employeeName = (id) => {
    if (!id) return '—';
    const match = employees.find((item) => String(read(item, 'id', 'Id')) === String(id));
    return match ? `${read(match, 'firstName', 'FirstName') ?? ''} ${read(match, 'lastName', 'LastName') ?? ''}`.trim() || String(id) : String(id);
  };
  const roleName = (id) => { const match = roles.find((item) => String(read(item, 'id', 'Id')) === String(id)); return match ? read(match, 'name', 'Name') : String(id); };
  const targetLabel = (entry) => {
    if (!entry.targetType) return '—';
    if (String(entry.targetType).toLowerCase() === 'role') return `Role · ${roleName(entry.targetId)}`;
    if (String(entry.targetType).toLowerCase() === 'employee') return `Employee · ${employeeName(entry.targetId)}`;
    return `${entry.targetType} · ${entry.targetId ?? ''}`;
  };
  // Permission keys are readable as-is; for employee role changes the details carry role IDs.
  const detailValues = (entry, values) => (values || []).map((value) => (String(entry.operation).includes('EmployeeRolesChanged') ? roleName(value) : value));

  const term = filter.trim().toLowerCase();
  const visible = state.items.filter((entry) => !term || [entry.operation, entry.targetType, targetLabel(entry), employeeName(entry.employeeId)].some((part) => String(part || '').toLowerCase().includes(term)));

  return (
    <div className="st-perm-page st-view-enter">
      <header className="st-page-heading"><div><div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Audit log</strong></div><span className="st-eyebrow">COMPANY HISTORY</span><h1>Audit log</h1><p>Who did what, and what changed. The actor is the person who performed the operation; the target is the role or employee that was changed.</p></div>
        <div className="st-page-heading__actions"><input className="st-perm-filter" type="search" placeholder="Filter loaded entries" value={filter} onChange={(event) => setFilter(event.target.value)} aria-label="Filter audit entries"/><button type="button" className="st-page-action" onClick={() => load(null)} disabled={state.loading}>Refresh</button></div></header>
      {state.error && <div className="st-perm-banner is-bad" role="alert">{state.error}</div>}
      <div className="st-perm-table" role="table" aria-label="Audit entries">
        <div className="st-perm-table__head" role="row"><span>When</span><span>Operation</span><span>Actor</span><span>Target</span><span>Result</span></div>
        {state.loading ? <p className="st-perm-muted">Loading audit log…</p> : !visible.length ? <p className="st-perm-muted">{state.items.length ? 'No loaded entries match the filter.' : 'No audit entries were returned.'}</p> : visible.map((entry) => {
          const details = entry.details && typeof entry.details === 'object' ? entry.details : null;
          const added = detailValues(entry, read(details, 'added', 'Added'));
          const removed = detailValues(entry, read(details, 'removed', 'Removed'));
          const module = read(details, 'module', 'Module');
          const ok = Number(entry.statusCode) >= 200 && Number(entry.statusCode) < 400;
          return <div key={entry.id} className="st-perm-table__row" role="row">
            <span>{formatWhen(entry.occurredAtUtc)}</span>
            <span><strong>{humanize(entry.operation)}</strong><small>{entry.operation}</small>
              {(module || added.length > 0 || removed.length > 0) && <span className="st-perm-diff">{module && <em>Module: {module}</em>}{added.length > 0 && <em className="is-added">+ {added.join(', ')}</em>}{removed.length > 0 && <em className="is-removed">− {removed.join(', ')}</em>}</span>}
            </span>
            <span>{employeeName(entry.employeeId)}</span>
            <span>{targetLabel(entry)}</span>
            <span><em className={`st-perm-status ${ok ? 'is-good' : 'is-bad'}`}>{entry.statusCode ?? '—'}</em></span>
          </div>;
        })}
      </div>
      {state.next !== null && !state.loading && <footer className="st-perm-more"><button type="button" className="st-page-action" onClick={() => load(state.next)} disabled={state.loadingMore}>{state.loadingMore ? 'Loading…' : 'Load older entries'}</button></footer>}
    </div>
  );
}
