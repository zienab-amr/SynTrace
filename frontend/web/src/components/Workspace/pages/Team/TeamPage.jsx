import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
import './team-page.css';
const Icon = WorkspaceIcon;
const read = (value, ...keys) => keys.map((key) => value?.[key]).find((item) => item !== undefined && item !== null);
export default function TeamPage({ employees = [], loading = false, error = '', isAdmin = false, onAddEmployee }) {
  return <div className="st-page st-team-page st-view-enter">
    <header className="st-page-heading"><div><div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Team</strong></div><span className="st-eyebrow">PEOPLE & ACCESS</span><h1>Team</h1><p>Company employees and their assigned workspace roles.</p></div><div className="st-page-heading__actions"><span className="st-page-count">{employees.length} team members</span>{isAdmin && <button type="button" className="st-page-action st-page-action--primary" onClick={onAddEmployee}><Icon name="plus" size={15}/> Add employee</button>}</div></header>
    <section className="st-data-table-card"><div className="st-data-table-heading"><div><h2>Employee directory</h2><p>Records returned by the authenticated company employee API.</p></div><span className="st-table-live"><i/> API records</span></div>
      {error && <div className="st-page-warning">Employee directory could not be loaded: {error}</div>}
      <div className="st-team-list"><div className="st-team-list__head"><span>EMPLOYEE</span><span>EMAIL</span><span>PHONE</span><span>ROLE</span></div>
      {employees.map((employee, index) => { const first = read(employee,'firstName','FirstName') || ''; const last = read(employee,'lastName','LastName') || ''; const name = `${first} ${last}`.trim() || read(employee,'name','Name') || 'Employee'; const email = read(employee,'email','Email') || '—'; const phone = read(employee,'phoneNumber','PhoneNumber') || '—'; const roles = read(employee,'roles','Roles') || []; const roleNames = Array.isArray(roles) ? roles.map((role) => read(role,'name','Name') || role).join(', ') : String(roles || ''); return <div className="st-team-list__row" key={read(employee,'id','Id') || email || index}><span className="st-team-person"><i>{name.split(/\s+/).slice(0,2).map((part)=>part[0]).join('').toUpperCase()}</i><strong>{name}</strong></span><span>{email}</span><span>{phone}</span><span><em>{roleNames || 'No role assigned'}</em></span></div>; })}
      {!loading && !employees.length && <div className="st-page-empty">No employees were returned for this company.</div>}{loading && <div className="st-page-empty">Loading team members…</div>}</div></section>
  </div>;
}
