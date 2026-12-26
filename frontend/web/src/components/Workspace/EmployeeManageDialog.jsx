import { useEffect, useState } from 'react';
import { deleteEmployee, getEmployeeRoleSet, replaceEmployeeRoleSet, updateEmployee } from '../../services/workspaceService.js';
import './workspace-dialog.css';

const pick = (record, ...keys) => keys.map((key) => record?.[key]).find((item) => item !== undefined && item !== null);
const messageOf = (error, fallback) => error?.data?.detail || error?.data?.message || error?.data?.title || error?.message || fallback;

// Admin tool for one employee: profile (PUT /api/Employee/update-employee), versioned role set
// (GET/PUT /api/employees/{id}/roles) and removal (DELETE /api/Employee/delete-employee).
export default function EmployeeManageDialog({ employee, companyRoles = [], currentEmployeeId = '', canUpdate = true, canAssignRoles = true, canDelete = true, onClose, onChanged }) {
  const employeeId = String(pick(employee, 'id', 'Id') ?? '');
  const [profile, setProfile] = useState({
    firstName: pick(employee, 'firstName', 'FirstName') ?? '',
    lastName: pick(employee, 'lastName', 'LastName') ?? '',
    email: pick(employee, 'email', 'Email') ?? '',
    phoneNumber: pick(employee, 'phoneNumber', 'PhoneNumber') ?? '',
  });
  const [roleState, setRoleState] = useState({ loading: canAssignRoles, error: '', revision: '', selected: [] });
  const [busy, setBusy] = useState('');
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [confirmDelete, setConfirmDelete] = useState(false);
  const isSelf = Boolean(currentEmployeeId) && currentEmployeeId === employeeId;

  const loadRoles = async () => {
    if (!canAssignRoles) return;
    setRoleState((current) => ({ ...current, loading: true, error: '' }));
    try {
      const set = await getEmployeeRoleSet(employeeId);
      const roles = pick(set, 'roles', 'Roles') || [];
      setRoleState({ loading: false, error: '', revision: String(pick(set, 'revision', 'Revision') ?? ''), selected: roles.map((role) => String(pick(role, 'id', 'Id'))) });
    } catch (cause) {
      setRoleState({ loading: false, error: messageOf(cause, 'Roles could not be loaded.'), revision: '', selected: [] });
    }
  };

  useEffect(() => { loadRoles(); /* eslint-disable-next-line react-hooks/exhaustive-deps */ }, [employeeId]);
  useEffect(() => {
    const onKeyDown = (event) => { if (event.key === 'Escape' && !busy) onClose(); };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [busy, onClose]);

  const run = async (name, action, success) => {
    setBusy(name); setError(''); setNotice('');
    try { await action(); setNotice(success); await onChanged?.(success); return true; }
    catch (cause) { setError(cause?.status === 409 ? 'The employee or role set changed on the server. The latest roles are being reloaded; review them before saving again.' : messageOf(cause, 'The request could not be completed.')); return false; }
    finally { setBusy(''); }
  };

  const saveProfile = (event) => {
    event.preventDefault();
    return run('profile', () => updateEmployee({
      employeeId, firstName: profile.firstName.trim(), lastName: profile.lastName.trim(),
      email: profile.email.trim() || null, phoneNumber: profile.phoneNumber.trim() || null,
    }), 'Employee profile updated.');
  };

  const saveRoles = async () => {
    const ok = await run('roles', () => replaceEmployeeRoleSet(employeeId, roleState.selected, roleState.revision), 'Roles updated.');
    // The revision changes after every write (and on a 409 conflict the set changed elsewhere): reload either way.
    await loadRoles();
    return ok;
  };

  const remove = async () => {
    const ok = await run('delete', () => deleteEmployee(employeeId), 'Employee removed.');
    if (ok) onClose();
  };

  const toggleRole = (roleId) => setRoleState((current) => ({
    ...current,
    selected: current.selected.includes(roleId) ? current.selected.filter((id) => id !== roleId) : [...current.selected, roleId],
  }));

  return (
    <div className="st-dialog-backdrop" role="presentation" onMouseDown={(event) => { if (event.target === event.currentTarget && !busy) onClose(); }}>
      <section className="st-dialog" role="dialog" aria-modal="true" aria-labelledby="st-employee-title">
        <header className="st-dialog__header">
          <div><span className="st-section-label">TEAM MEMBER</span><h2 id="st-employee-title">Manage employee</h2><p>{`${profile.firstName} ${profile.lastName}`.trim() || 'Employee'} · ID {employeeId}</p></div>
          <button type="button" className="st-dialog__close" onClick={onClose} disabled={Boolean(busy)} aria-label="Close dialog">×</button>
        </header>
        <div className="st-dialog__form">
          <form onSubmit={saveProfile} className="st-dialog__form"><fieldset disabled={!canUpdate} style={{ border: 0, padding: 0, margin: 0, display: 'contents' }}>
            <div className="st-dialog__row">
              <label>First name<input required maxLength={100} value={profile.firstName} onChange={(event) => setProfile({ ...profile, firstName: event.target.value })}/></label>
              <label>Last name<input required maxLength={100} value={profile.lastName} onChange={(event) => setProfile({ ...profile, lastName: event.target.value })}/></label>
            </div>
            <div className="st-dialog__row">
              <label>Email<input type="email" maxLength={256} value={profile.email} onChange={(event) => setProfile({ ...profile, email: event.target.value })}/></label>
              <label>Phone <span>Optional</span><input type="tel" maxLength={40} value={profile.phoneNumber} onChange={(event) => setProfile({ ...profile, phoneNumber: event.target.value })}/></label>
            </div>
            </fieldset>
            {canUpdate ? <footer className="st-dialog__footer"><button type="submit" className="st-dialog__submit" disabled={Boolean(busy)}>{busy === 'profile' ? 'Saving…' : 'Save profile'}</button></footer> : <p className="st-dialog__hint">You do not have permission to edit employee profiles.</p>}
          </form>

          {canAssignRoles && <>
          <div className="st-dialog__section-heading"><div><strong>Roles</strong><span>Replaces the employee&apos;s full role set. Requires the assign-roles permission.</span></div></div>
          {roleState.loading ? <p className="st-dialog__hint">Loading roles…</p> : roleState.error ? <div className="st-dialog__error" role="alert">{roleState.error}</div> : <>
            <div className="st-dialog__point-list">
              {companyRoles.map((role) => {
                const id = String(pick(role, 'id', 'Id')); const name = pick(role, 'name', 'Name') ?? id;
                return <label key={id} style={{ display: 'flex', gap: 8, alignItems: 'center' }}><input type="checkbox" checked={roleState.selected.includes(id)} onChange={() => toggleRole(id)} disabled={Boolean(busy)}/>{name}</label>;
              })}
              {!companyRoles.length && <p className="st-dialog__hint">No company roles were returned.</p>}
            </div>
            <footer className="st-dialog__footer"><button type="button" className="st-dialog__submit" onClick={saveRoles} disabled={Boolean(busy) || !roleState.revision}>{busy === 'roles' ? 'Saving…' : 'Save roles'}</button></footer>
          </>}
          </>}

          {error && <div className="st-dialog__error" role="alert">{error}</div>}
          {notice && <p className="st-dialog__hint" role="status">{notice}</p>}

          {canDelete && <>
          <div className="st-dialog__section-heading"><div><strong>Remove employee</strong><span>{isSelf ? 'You cannot remove your own account here.' : 'Permanently deletes this employee from the company.'}</span></div></div>
          <footer className="st-dialog__footer">
            {confirmDelete
              ? <><button type="button" className="st-dialog__cancel" onClick={() => setConfirmDelete(false)} disabled={Boolean(busy)}>Keep employee</button><button type="button" className="st-dialog__submit" onClick={remove} disabled={Boolean(busy) || isSelf}>{busy === 'delete' ? 'Removing…' : 'Confirm removal'}</button></>
              : <button type="button" className="st-dialog__cancel" onClick={() => setConfirmDelete(true)} disabled={Boolean(busy) || isSelf}>Remove employee…</button>}
          </footer>
          </>}
        </div>
      </section>
    </div>
  );
}
