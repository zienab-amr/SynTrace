import { usePermissions } from '../../../../context/PermissionsContext.jsx';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { createRole, deleteRole, getCompanyRoles, renameRole } from '../../../../services/workspaceService.js';
import { getPermissionCatalog, getRolePermissionDefaults, getRolePermissions, saveRolePermissions } from '../../../../services/permissionsService.js';
import './permissions-pages.css';

const read = (value, ...keys) => keys.map((key) => value?.[key]).find((item) => item !== undefined && item !== null);
const errorText = (error, fallback) => error?.data?.detail || error?.data?.message || error?.data?.title || error?.message || fallback;

// Role permission editor: GET /api/permissions/catalog, GET/PUT /api/roles/{id}/permissions (Module mode, with revision),
// and the optional GET /api/roles/{id}/permission-defaults suggestions. The server decides what is assignable; the UI only
// disables what the catalog marks assignable = false.
export default function RolesPermissionsPage({ canManage = false, canCreate = false, canUpdate = false, canDelete = false, onChanged, onRolesChanged, onAddEmployee }) {
  const { canDelegate, delegatable } = usePermissions();
  // When the backend reports the caller's delegatable set, a permission outside it can never be granted from here.
  const notDelegableByMe = (key) => delegatable.size > 0 && !canDelegate(key);
  const [roles, setRoles] = useState({ loading: true, error: '', items: [] });
  const [catalog, setCatalog] = useState({ loading: true, error: '', modules: [] });
  const [selectedId, setSelectedId] = useState('');
  const [role, setRole] = useState({ loading: false, error: '', data: null, defaults: null });
  const [draft, setDraft] = useState({});
  const [busyModule, setBusyModule] = useState('');
  const [notice, setNotice] = useState({ tone: '', text: '' });
  const [roleForm, setRoleForm] = useState({ mode: '', name: '', busy: false, error: '' });
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [guideOpen, setGuideOpen] = useState(false);

  useEffect(() => {
    let active = true;
    if (!canManage) setCatalog({ loading: false, error: '', modules: [] });
    getCompanyRoles()
      .then((items) => { if (!active) return; setRoles({ loading: false, error: '', items }); const first = String(read(items[0], 'id', 'Id') ?? ''); setSelectedId((current) => current || first); })
      .catch((error) => active && setRoles({ loading: false, error: errorText(error, 'Roles could not be loaded.'), items: [] }));
    (canManage ? getPermissionCatalog() : Promise.resolve([]))
      .then((modules) => active && setCatalog({ loading: false, error: '', modules }))
      .catch((error) => active && setCatalog({ loading: false, error: errorText(error, 'The permission catalog could not be loaded.'), modules: [] }));
    return () => { active = false; };
  }, []);

  const loadRole = useCallback(async (roleId) => {
    if (!roleId) return;
    setRole((current) => ({ ...current, loading: true, error: '' }));
    try {
      const [data, defaults] = await Promise.all([getRolePermissions(roleId), getRolePermissionDefaults(roleId).catch(() => null)]);
      setRole({ loading: false, error: '', data, defaults });
      setDraft({});
    } catch (error) {
      setRole({ loading: false, error: errorText(error, 'The role permissions could not be loaded.'), data: null, defaults: null });
    }
  }, []);

  useEffect(() => { setNotice({ tone: '', text: '' }); loadRole(selectedId); }, [selectedId, loadRole]);
  // Another administrator (or this one) may change permissions elsewhere: refresh when the effective permissions move.
  useEffect(() => {
    const onChanged = () => loadRole(selectedId);
    window.addEventListener('st:permissions-changed', onChanged);
    return () => window.removeEventListener('st:permissions-changed', onChanged);
  }, [selectedId, loadRole]);

  const granted = useMemo(() => new Set((role.data?.permissions || []).map((key) => key.toLowerCase())), [role.data]);
  const suggested = useMemo(() => new Set((role.defaults?.suggestedAdditions || []).map((key) => key.toLowerCase())), [role.defaults]);
  const selectedFor = (module) => {
    if (draft[module.module]) return draft[module.module];
    return new Set(module.permissions.filter((permission) => granted.has(permission.key.toLowerCase())).map((permission) => permission.key));
  };
  const isDirty = (module) => {
    if (!draft[module.module]) return false;
    const current = new Set(module.permissions.filter((permission) => granted.has(permission.key.toLowerCase())).map((permission) => permission.key));
    const next = draft[module.module];
    return current.size !== next.size || [...next].some((key) => !current.has(key));
  };
  const toggle = (module, key) => setDraft((current) => {
    const next = new Set(selectedFor(module));
    if (next.has(key)) next.delete(key); else next.add(key);
    return { ...current, [module.module]: next };
  });
  const addSuggested = (module) => setDraft((current) => {
    const next = new Set(selectedFor(module));
    module.permissions.filter((permission) => permission.assignable && suggested.has(permission.key.toLowerCase())).forEach((permission) => next.add(permission.key));
    return { ...current, [module.module]: next };
  });

  const saveModule = async (module) => {
    if (!role.data || !draft[module.module]) return;
    // Reserved (non-assignable) keys are never stored on a role and the API rejects them with 400, so only assignable keys are sent.
    const assignable = new Set(module.permissions.filter((permission) => permission.assignable).map((permission) => permission.key));
    const permissions = [...draft[module.module]].filter((key) => assignable.has(key));
    setBusyModule(module.module); setNotice({ tone: '', text: '' });
    try {
      await saveRolePermissions(role.data.roleId, { mode: 'Module', module: module.module, permissions, revision: role.data.revision });
      setNotice({ tone: 'good', text: `${module.module} permissions saved.` });
      await loadRole(role.data.roleId);
      onChanged?.();
    } catch (error) {
      if (error?.status === 409) {
        await loadRole(role.data.roleId);
        setNotice({ tone: 'warn', text: 'These permissions were changed by someone else. The latest values are shown below; review them before saving again.' });
      } else if (error?.status === 403) setNotice({ tone: 'bad', text: 'You do not have permission to change role permissions.' });
      else setNotice({ tone: 'bad', text: errorText(error, 'The permissions could not be saved.') });
    } finally { setBusyModule(''); }
  };

  const reloadRoles = async (selectId) => {
    const items = await getCompanyRoles();
    setRoles({ loading: false, error: '', items });
    if (selectId !== undefined) setSelectedId(selectId || String(read(items[0], 'id', 'Id') ?? ''));
    onRolesChanged?.(items);
    return items;
  };
  const submitRoleForm = async (event) => {
    event.preventDefault();
    const name = roleForm.name.trim();
    if (!name) { setRoleForm((current) => ({ ...current, error: 'Enter a role name.' })); return; }
    setRoleForm((current) => ({ ...current, busy: true, error: '' }));
    try {
      if (roleForm.mode === 'create') {
        await createRole(name);
        const before = new Set(roles.items.map((item) => String(read(item, 'id', 'Id'))));
        const items = await reloadRoles();
        const created = items.find((item) => !before.has(String(read(item, 'id', 'Id'))));
        if (created) setSelectedId(String(read(created, 'id', 'Id')));
        setNotice({ tone: 'good', text: `Role “${name}” created. Choose its permissions below.` });
      } else {
        await renameRole(selectedId, name);
        await reloadRoles(selectedId);
        await loadRole(selectedId);
        setNotice({ tone: 'good', text: 'Role renamed.' });
      }
      setRoleForm({ mode: '', name: '', busy: false, error: '' });
    } catch (error) {
      setRoleForm((current) => ({ ...current, busy: false, error: error?.status === 409 ? 'A role with this name already exists.' : errorText(error, 'The role could not be saved.') }));
    }
  };
  const removeRole = async () => {
    setRoleForm((current) => ({ ...current, busy: true, error: '' }));
    try {
      await deleteRole(selectedId);
      setConfirmDelete(false);
      setNotice({ tone: 'good', text: 'Role deleted.' });
      await reloadRoles('');
    } catch (error) {
      setNotice({ tone: 'bad', text: error?.status === 409 ? 'This role is still assigned to employees. Reassign them first.' : errorText(error, 'The role could not be deleted.') });
      setConfirmDelete(false);
    } finally { setRoleForm((current) => ({ ...current, busy: false })); }
  };

  const roleName = role.data?.roleName || read(roles.items.find((item) => String(read(item, 'id', 'Id')) === selectedId), 'name', 'Name') || '';

  return (
    <div className="st-perm-page st-view-enter">
      <header className="st-page-heading"><div><div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Roles &amp; permissions</strong></div><span className="st-eyebrow">ACCESS CONTROL</span><h1>Roles &amp; permissions</h1><p>Choose what each role can do. Changes apply to every employee holding the role.</p></div>
        <div className="st-page-heading__actions">
          <button type="button" className="st-page-action" onClick={() => setGuideOpen((value) => !value)} aria-expanded={guideOpen}>Test with a limited employee</button>
          {canCreate && <button type="button" className="st-page-action st-page-action--primary" onClick={() => { setRoleForm({ mode: 'create', name: '', busy: false, error: '' }); }}>+ New role</button>}
        </div></header>
      {guideOpen && <div className="st-perm-banner is-info st-perm-guide">
        <strong>Try the app as a regular employee</strong>
        <ol>
          <li>Create a role, for example “Viewer”, with <b>New role</b>.</li>
          <li>Select only the permissions it should have (for example Projects.Read and Clients.Read) and save each module.</li>
          <li>Add an employee with that role{onAddEmployee ? <> — <button type="button" className="st-perm-link" onClick={onAddEmployee}>add employee now</button></> : ' from the Team page'}.</li>
          <li>Sign out, then sign in with that employee&apos;s email and password. Pages and buttons appear only for the permissions the role holds.</li>
        </ol>
      </div>}
      {roleForm.mode === 'create' && <form className="st-perm-roleform" onSubmit={submitRoleForm}>
        <label>New role name<input autoFocus maxLength={256} value={roleForm.name} onChange={(event) => setRoleForm({ ...roleForm, name: event.target.value, error: '' })} placeholder="e.g. Viewer"/></label>
        <button type="submit" className="st-page-action st-page-action--primary" disabled={roleForm.busy}>{roleForm.busy ? 'Creating…' : 'Create role'}</button>
        <button type="button" className="st-page-action" onClick={() => setRoleForm({ mode: '', name: '', busy: false, error: '' })} disabled={roleForm.busy}>Cancel</button>
        {roleForm.error && <p className="st-perm-roleform__error" role="alert">{roleForm.error}</p>}
      </form>}
      {roles.error && <div className="st-perm-banner is-bad" role="alert">{roles.error}</div>}
      {catalog.error && <div className="st-perm-banner is-bad" role="alert">{catalog.error}</div>}
      <div className="st-perm-layout">
        <nav className="st-perm-roles" aria-label="Roles">
          {roles.loading ? <p className="st-perm-muted">Loading roles…</p> : roles.items.map((item) => {
            const id = String(read(item, 'id', 'Id') ?? '');
            return <button key={id} type="button" className={id === selectedId ? 'is-active' : ''} onClick={() => setSelectedId(id)}>{read(item, 'name', 'Name') || id}</button>;
          })}
          {!roles.loading && !roles.items.length && !roles.error && <p className="st-perm-muted">No roles were returned.</p>}
        </nav>
        <section className="st-perm-editor" aria-live="polite">
          {role.loading || catalog.loading ? <p className="st-perm-muted">Loading permissions…</p> : role.error ? <div className="st-perm-banner is-bad" role="alert">{role.error}</div> : !role.data ? <p className="st-perm-muted">Select a role.</p> : <>
            <div className="st-perm-editor__title"><h2>{roleName}</h2>{!canManage && <span className="st-perm-tag">Read only</span>}
              <span className="st-perm-editor__spacer"/>
              {canUpdate && roleForm.mode !== 'rename' && <button type="button" className="st-page-action" onClick={() => setRoleForm({ mode: 'rename', name: roleName, busy: false, error: '' })}>Rename</button>}
              {canDelete && !confirmDelete && <button type="button" className="st-page-action" onClick={() => setConfirmDelete(true)}>Delete</button>}
              {confirmDelete && <><span className="st-perm-muted">Delete this role?</span><button type="button" className="st-page-action" onClick={() => setConfirmDelete(false)} disabled={roleForm.busy}>Keep</button><button type="button" className="st-page-action st-page-action--primary" onClick={removeRole} disabled={roleForm.busy}>{roleForm.busy ? 'Deleting…' : 'Confirm delete'}</button></>}
            </div>
            {roleForm.mode === 'rename' && <form className="st-perm-roleform" onSubmit={submitRoleForm}>
              <label>Role name<input autoFocus maxLength={256} value={roleForm.name} onChange={(event) => setRoleForm({ ...roleForm, name: event.target.value, error: '' })}/></label>
              <button type="submit" className="st-page-action st-page-action--primary" disabled={roleForm.busy}>{roleForm.busy ? 'Saving…' : 'Save name'}</button>
              <button type="button" className="st-page-action" onClick={() => setRoleForm({ mode: '', name: '', busy: false, error: '' })} disabled={roleForm.busy}>Cancel</button>
              {roleForm.error && <p className="st-perm-roleform__error" role="alert">{roleForm.error}</p>}
            </form>}
            {role.defaults?.suggestedAdditions?.length > 0 && <div className="st-perm-banner is-info">{role.defaults.suggestedAdditions.length} suggested {role.defaults.suggestedAdditions.length === 1 ? 'permission is' : 'permissions are'} available for this role. They are only applied when you select them and save.</div>}
            {notice.text && <div className={`st-perm-banner is-${notice.tone || 'info'}`} role="status">{notice.text}</div>}
            {catalog.modules.map((module) => {
              const selected = selectedFor(module);
              const dirty = isDirty(module);
              const hasSuggestions = module.permissions.some((permission) => permission.assignable && suggested.has(permission.key.toLowerCase()) && !selected.has(permission.key));
              return <article key={module.module} className="st-perm-module">
                <header><div><h3>{module.module}</h3><span>{module.permissions.filter((permission) => selected.has(permission.key) || (!permission.assignable && granted.has(permission.key.toLowerCase()))).length} of {module.permissions.length} granted</span></div>
                  {canManage && <div className="st-perm-module__actions">
                    {hasSuggestions && <button type="button" className="st-page-action" onClick={() => addSuggested(module)} disabled={Boolean(busyModule)}>Select suggested</button>}
                    <button type="button" className="st-page-action st-page-action--primary" onClick={() => saveModule(module)} disabled={!dirty || Boolean(busyModule)}>{busyModule === module.module ? 'Saving…' : 'Save module'}</button>
                  </div>}
                </header>
                <ul>
                  {module.permissions.map((permission) => {
                    const locked = !permission.assignable || notDelegableByMe(permission.key);
                    const checked = locked ? granted.has(permission.key.toLowerCase()) : selected.has(permission.key);
                    return <li key={permission.key}>
                      <label className={locked || !canManage ? 'is-disabled' : ''}>
                        <input type="checkbox" checked={checked} disabled={locked || !canManage || Boolean(busyModule)} onChange={() => toggle(module, permission.key)}/>
                        <span><strong>{permission.label}</strong><small>{permission.key}</small></span>
                        {locked && <em className="st-perm-tag">Company admin only</em>}
                        {!locked && suggested.has(permission.key.toLowerCase()) && !granted.has(permission.key.toLowerCase()) && <em className="st-perm-tag is-suggested">Suggested</em>}
                      </label>
                    </li>;
                  })}
                </ul>
              </article>;
            })}
          </>}
        </section>
      </div>
    </div>
  );
}
