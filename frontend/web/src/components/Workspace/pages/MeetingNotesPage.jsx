import { useMemo, useState } from 'react';
import WorkspaceIcon from '../common/WorkspaceIcon.jsx';
import './meeting-notes-page.css';
const Icon = WorkspaceIcon;
function read(value, camel, pascal) { return value?.[camel] ?? value?.[pascal]; }
function idOf(source) { return String(read(source, 'id', 'Id') ?? ''); }
function statusOf(source) { return String(read(source, 'status', 'Status') ?? 'Unknown'); }
function normalize(value) { return String(value ?? '').replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' '); }
function formatDate(value, withTime = false) {
  if (!value) return 'Date not supplied';
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? 'Date not supplied' : date.toLocaleString('en-US', withTime ? { month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit' } : { month: 'short', day: 'numeric', year: 'numeric' });
}
function statusClass(value) {
  const normalized = String(value).replace(/[_\s-]/g, '').toLowerCase();
  if (normalized === 'published' || normalized === 'approved') return 'is-good';
  if (normalized === 'processing' || normalized === 'pendingextraction') return 'is-processing';
  if (normalized === 'extractionfailed' || normalized === 'rejected') return 'is-failed';
  return 'is-muted';
}

export default function MeetingNotesPage({ sources = [], projects = [], clients = [], loading = false, error = '', query = '', canCreate = true, onCreate, onRefresh, onOpenSource }) {
  const [statusFilter, setStatusFilter] = useState('');
  const [modeFilter, setModeFilter] = useState('');
  const [inputFilter, setInputFilter] = useState('');
  const [dateFrom, setDateFrom] = useState('');
  const [dateTo, setDateTo] = useState('');
  const [clientFilter, setClientFilter] = useState('');
  const [projectFilter, setProjectFilter] = useState('');
  const projectById = useMemo(() => new Map(projects.map((project) => [String(read(project, 'projectId', 'ProjectId') ?? read(project, 'id', 'Id') ?? ''), project])), [projects]);
  const clientById = useMemo(() => new Map(clients.map((client) => [String(read(client, 'clientId', 'ClientId') ?? read(client, 'id', 'Id') ?? ''), client])), [clients]);
  const notes = useMemo(() => sources.filter((source) => String(read(source, 'kind', 'Kind') || '').replace(/[\s_-]/g, '').toLowerCase() === 'meetingnotes'), [sources]);
  const term = query.trim().toLowerCase();
  const visibleNotes = notes.filter((note) => {
    const project = projectById.get(String(read(note, 'projectId', 'ProjectId') || ''));
    const client = clientById.get(String(read(note, 'clientId', 'ClientId') || ''));
    const title = read(note, 'title', 'Title') || 'Untitled meeting';
    const status = statusOf(note);
    const mode = read(note, 'meetingMode', 'MeetingMode') || '';
    const input = read(note, 'meetingSourceType', 'MeetingSourceType') || '';
    const dateValue = read(note, 'meetingAt', 'MeetingAt') || read(note, 'createdAt', 'CreatedAt');
    const parsedDate = dateValue ? new Date(dateValue) : null;
    const date = parsedDate && !Number.isNaN(parsedDate.getTime()) ? `${parsedDate.getFullYear()}-${String(parsedDate.getMonth() + 1).padStart(2, '0')}-${String(parsedDate.getDate()).padStart(2, '0')}` : '';
    const matchesDate = (!dateFrom || (date && date >= dateFrom)) && (!dateTo || (date && date <= dateTo));
    const matchesQuery = !term || [title, status, mode, input, project && (read(project, 'projectName', 'ProjectName') || read(project, 'name', 'Name')), client && (read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name')), idOf(note)].some((value) => String(value || '').toLowerCase().includes(term));
    return matchesQuery && matchesDate && (!statusFilter || status.toLowerCase() === statusFilter.toLowerCase()) && (!modeFilter || mode === modeFilter) && (!inputFilter || input === inputFilter) && (!clientFilter || String(read(note, 'clientId', 'ClientId') || '') === clientFilter) && (!projectFilter || String(read(note, 'projectId', 'ProjectId') || '') === projectFilter);
  });
  const counts = {
    total: notes.length,
    processing: notes.filter((note) => ['processing', 'pendingextraction'].includes(statusOf(note).replace(/[\s_-]/g, '').toLowerCase())).length,
    review: notes.filter((note) => statusOf(note).replace(/[\s_-]/g, '').toLowerCase() === 'awaitingreview').length,
    published: notes.filter((note) => statusOf(note).toLowerCase() === 'published').length,
  };
  const clearFilters = () => { setStatusFilter(''); setModeFilter(''); setInputFilter(''); setDateFrom(''); setDateTo(''); setClientFilter(''); setProjectFilter(''); };

  return <div className="st-page st-meeting-notes-page st-view-enter">
    <header className="st-page-heading"><div><div className="st-breadcrumb"><span>Workspace</span><b>/</b><strong>Meeting notes</strong></div><span className="st-eyebrow">MEETING RECORDS</span><h1>Meeting Notes</h1><p>Capture the original discussion, track extraction progress and review what enters the company knowledge base.</p></div><div className="st-page-heading__actions"><span className="st-page-count">{visibleNotes.length} of {notes.length} notes</span><button type="button" className="st-page-action" onClick={onRefresh} disabled={loading}><Icon name="refresh" size={15}/> Refresh</button><button type="button" className="st-page-action st-page-action--primary" onClick={onCreate} hidden={!canCreate}><Icon name="plus" size={15}/> New note</button></div></header>
    <section className="st-meeting-metrics" aria-label="Meeting note processing summary"><div><span>ALL NOTES</span><strong>{counts.total}</strong><small>Saved meeting records</small></div><div><span>PROCESSING</span><strong>{counts.processing}</strong><small>Extraction in progress</small></div><div><span>AWAITING REVIEW</span><strong>{counts.review}</strong><small>Evidence ready for review</small></div><div><span>PUBLISHED</span><strong>{counts.published}</strong><small>Added to knowledge base</small></div></section>
    {error && <div className="st-page-warning"><Icon name="info" size={16}/> Meeting notes could not be loaded: {error}</div>}
    <section className="st-data-table-card"><div className="st-data-table-heading"><div><h2>Saved meeting records</h2><p>Choose a note to inspect the original source, extracted evidence and review status.</p></div><span className="st-table-live"><i/> Knowledge source API</span></div>
      <div className="st-directory-toolbar"><label><span>Extraction status</span><select value={statusFilter} onChange={(event) => setStatusFilter(event.target.value)}><option value="">All statuses</option>{['PendingExtraction','Processing','ExtractionFailed','AwaitingReview','Published','Rejected'].map((value) => <option key={value} value={value}>{normalize(value)}</option>)}</select></label><label><span>Meeting mode</span><select value={modeFilter} onChange={(event) => setModeFilter(event.target.value)}><option value="">Any mode</option><option value="Online">Online</option><option value="InPerson">In person</option></select></label><label><span>Content source</span><select value={inputFilter} onChange={(event) => setInputFilter(event.target.value)}><option value="">Any source</option><option value="ManualNotes">Manual notes</option><option value="Transcript">Transcript</option><option value="LiveTranscript">Live transcript</option></select></label><label><span>Client</span><select value={clientFilter} onChange={(event) => { setClientFilter(event.target.value); setProjectFilter(''); }}><option value="">Any client</option>{clients.map((client) => { const id = String(read(client, 'clientId', 'ClientId') ?? read(client, 'id', 'Id') ?? ''); return <option key={id} value={id}>{read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name') || id}</option>; })}</select></label><label><span>Project</span><select value={projectFilter} onChange={(event) => setProjectFilter(event.target.value)}><option value="">Any project</option>{projects.filter((project) => !clientFilter || String(read(project, 'clientId', 'ClientId') || '') === clientFilter).map((project) => { const id = String(read(project, 'projectId', 'ProjectId') ?? read(project, 'id', 'Id') ?? ''); return <option key={id} value={id}>{read(project, 'projectName', 'ProjectName') || read(project, 'name', 'Name') || id}</option>; })}</select></label><label><span>From date</span><input type="date" value={dateFrom} onChange={(event) => setDateFrom(event.target.value)}/></label><label><span>Through date</span><input type="date" value={dateTo} onChange={(event) => setDateTo(event.target.value)}/></label><button type="button" className="st-directory-clear" onClick={clearFilters} disabled={!statusFilter && !modeFilter && !inputFilter && !dateFrom && !dateTo && !clientFilter && !projectFilter}>Clear filters</button></div>
      <div className="st-meeting-note-list">{visibleNotes.map((note) => {
        const id = idOf(note);
        const title = read(note, 'title', 'Title') || 'Untitled meeting';
        const status = statusOf(note);
        const project = projectById.get(String(read(note, 'projectId', 'ProjectId') || ''));
        const client = clientById.get(String(read(note, 'clientId', 'ClientId') || ''));
        const mode = read(note, 'meetingMode', 'MeetingMode');
        const input = read(note, 'meetingSourceType', 'MeetingSourceType');
        const date = read(note, 'meetingAt', 'MeetingAt') || read(note, 'createdAt', 'CreatedAt');
        const version = read(note, 'version', 'Version');
        return <button type="button" className="st-meeting-note-row" key={id || title} onClick={() => onOpenSource(note)}>
          <span className="st-meeting-note-icon"><Icon name="calendar" size={18}/></span>
          <span className="st-meeting-note-main"><strong>{title}</strong><small>{client ? (read(client, 'clientName', 'ClientName') || read(client, 'name', 'Name')) : 'Client not linked'}{project ? ` · ${read(project, 'projectName', 'ProjectName') || read(project, 'name', 'Name')}` : ''}</small><small>{formatDate(date, true)} · {normalize(mode || 'Meeting mode unavailable')} · {normalize(input || 'Input type unavailable')}</small></span>
          <span className="st-meeting-note-meta"><em className={`st-inline-status ${statusClass(status)}`}>{normalize(status)}</em><small>Version {version ?? '—'}</small></span>
          <span className="st-meeting-note-open">Open <Icon name="arrow" size={14}/></span>
        </button>;
      })}
      {!loading && visibleNotes.length === 0 && <div className="st-page-empty">{notes.length ? 'No meeting notes match these filters.' : 'No meeting notes have been saved yet. Create a note to start building the project record.'}</div>}
      {loading && <div className="st-page-empty">Loading meeting notes…</div>}</div>
    </section>
  </div>;
}
