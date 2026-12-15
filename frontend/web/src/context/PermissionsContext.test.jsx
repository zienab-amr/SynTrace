import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

globalThis.IS_REACT_ACT_ENVIRONMENT = true;
const getMyPermissions = vi.fn();
vi.mock('../services/permissionsService.js', () => ({ getMyPermissions: (...args) => getMyPermissions(...args) }));
vi.mock('./AuthContext.jsx', () => ({ useAuth: () => ({ status: 'authenticated' }) }));

const { PermissionsProvider, usePermissions } = await import('./PermissionsContext.jsx');
const { sessionScope } = await import('../lib/sessionScope.js');

let latest;
function Probe() { latest = usePermissions(); return null; }
const snapshot = (over = {}) => ({ permissions: ['Projects.Read'], delegatable: ['Projects.Read'], roles: [{ id: '1', name: 'Admin' }], revision: 'r1', employeeId: 'e1', companyId: 'c1', isOrganizationManager: true, ...over });

async function mount() {
  const container = document.createElement('div');
  const root = createRoot(container);
  await act(async () => { root.render(<PermissionsProvider><Probe/></PermissionsProvider>); });
  return () => act(async () => root.unmount());
}

describe('PermissionsProvider', () => {
  let unmount;
  beforeEach(() => { vi.useFakeTimers({ shouldAdvanceTime: true }); getMyPermissions.mockReset(); });
  afterEach(async () => { await unmount?.(); vi.useRealTimers(); });

  it('grants only the effective permission keys, never by role name', async () => {
    getMyPermissions.mockResolvedValue(snapshot());
    unmount = await mount();
    expect(latest.can('Projects.Read')).toBe(true);
    expect(latest.can('Roles.Delete')).toBe(false); // role is called "Admin" but holds no such key: still denied
    expect(latest.isOrganizationManager).toBe(true);
    expect(latest.canDelegate('Projects.Read')).toBe(true);
    expect(latest.canDelegate('Roles.Delete')).toBe(false);
  });

  it('fails closed when permissions cannot be verified', async () => {
    getMyPermissions.mockRejectedValue(Object.assign(new Error('x'), { status: 500 }));
    unmount = await mount();
    expect(latest.status).toBe('error');
    expect(latest.can('Projects.Read')).toBe(false);
    expect(latest.canAny('Projects.Read', 'Jira.Read')).toBe(false);
  });

  it('drops protected caches when the permission revision changes', async () => {
    getMyPermissions.mockResolvedValueOnce(snapshot());
    unmount = await mount();
    const clear = vi.fn();
    const off = sessionScope.registerCache(clear);
    getMyPermissions.mockResolvedValueOnce(snapshot({ revision: 'r2', permissions: [] }));
    await act(async () => { await latest.refresh(); });
    expect(clear).toHaveBeenCalledWith('permissions-changed');
    expect(latest.can('Projects.Read')).toBe(false);
    off();
  });

  it('treats an account change as a full session reset', async () => {
    getMyPermissions.mockResolvedValueOnce(snapshot());
    unmount = await mount();
    const clear = vi.fn();
    const off = sessionScope.registerCache(clear);
    getMyPermissions.mockResolvedValueOnce(snapshot({ employeeId: 'e2', companyId: 'c2' }));
    await act(async () => { await latest.refresh(); });
    expect(clear).toHaveBeenCalledWith('account-switched');
    off();
  });

  it('fails closed and clears protected caches immediately after a 403 hint, then broadcasts reverified state', async () => {
    getMyPermissions.mockResolvedValueOnce(snapshot());
    unmount = await mount();
    const clear = vi.fn();
    const off = sessionScope.registerCache(clear);
    let resolveRefresh;
    getMyPermissions.mockImplementationOnce(() => new Promise((resolve) => { resolveRefresh = resolve; }));
    const changed = vi.fn();
    window.addEventListener('st:permissions-changed', changed);
    await act(async () => { window.dispatchEvent(new Event('st:permissions-stale')); });
    expect(latest.ready).toBe(false);
    expect(latest.can('Projects.Read')).toBe(false);
    expect(clear).toHaveBeenCalledWith('permissions-unverified');
    await act(async () => { resolveRefresh(snapshot({ permissions: [], delegatable: [] })); });
    expect(latest.ready).toBe(true);
    expect(latest.can('Projects.Read')).toBe(false);
    expect(changed).toHaveBeenCalledWith(expect.objectContaining({ detail: expect.objectContaining({ reverified: true }) }));
    window.removeEventListener('st:permissions-changed', changed);
    off();
  });

  it('refreshes on authorization events', async () => {
    getMyPermissions.mockResolvedValue(snapshot());
    unmount = await mount();
    const calls = getMyPermissions.mock.calls.length;
    await act(async () => { window.dispatchEvent(new Event('st:authorization-event')); });
    expect(getMyPermissions.mock.calls.length).toBeGreaterThan(calls);
  });
});
