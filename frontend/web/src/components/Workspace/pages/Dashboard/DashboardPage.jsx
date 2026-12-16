import { useEffect, useRef, useState } from 'react';
import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
import './dashboard-page.css';
const Icon = WorkspaceIcon;

// Counts up to the new value (600 ms, ease-out). Non-numeric values such as "—" keep their text and "1000+" keeps its suffix;
// reduced motion jumps straight to the value.
function AnimatedValue({ value }) {
  const match = /^(\d+)(\D*)$/.exec(String(value ?? ''));
  const target = match ? Number(match[1]) : null;
  const suffix = match ? match[2] : '';
  const [shown, setShown] = useState(0);
  const previous = useRef(0);
  useEffect(() => {
    if (target === null) return undefined;
    const reduced = typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
    const from = previous.current;
    previous.current = target;
    if (reduced || from === target) { setShown(target); return undefined; }
    let frame = 0;
    const start = performance.now();
    const tick = (now) => {
      const progress = Math.min(1, (now - start) / 600);
      setShown(Math.round(from + (target - from) * (1 - (1 - progress) ** 3)));
      if (progress < 1) frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(frame);
  }, [target]);
  return target === null ? <>{value}</> : <>{shown}{suffix}</>;
}

const shortcuts = [
  { id: 'projects', icon: 'folder', title: 'Projects', description: 'Project portfolio and delivery records', action: 'Open projects', tone: 'blue' },
  { id: 'knowledge', icon: 'book', title: 'Knowledge sources', description: 'Documents, requirements and meeting notes', action: 'Explore knowledge', tone: 'mint' },
  { id: 'graph', icon: 'graph', title: 'Knowledge Graph', description: 'Connections across projects and knowledge', action: 'Explore graph', tone: 'violet' },
  { id: 'meetings', icon: 'calendar', title: 'Meeting AI', description: 'Meeting analysis and extracted evidence', action: 'Open Meeting AI', tone: 'amber' },
  { id: 'assistant', icon: 'spark', title: 'AI Assistant', description: 'Ask questions across your workspace', action: 'Start a chat', tone: 'cyan' },
  { id: 'integrations', icon: 'plug', title: 'Integrations', description: 'Manage Jira and GitHub connections', action: 'Manage links', tone: 'slate' },
];


const LIFECYCLE = [
  { id: 'inProgress', label: 'In progress', color: '#36b9ff' },
  { id: 'notStarted', label: 'Not started', color: '#8798ad' },
  { id: 'onHold', label: 'On hold', color: '#f0ad55' },
  { id: 'completed', label: 'Completed', color: '#20dda8' },
  { id: 'cancelled', label: 'Cancelled', color: '#ef7180' },
  { id: 'archived', label: 'Archived', color: '#b7c2d0' },
  { id: 'unreported', label: 'Status not reported', color: '#d8dfe8' },
];
// Backend ProjectStatus enum order: NotStarted, InProgress, OnHold, Completed, Cancelled, Archived.
const LIFECYCLE_BY_INDEX = ['notStarted', 'inProgress', 'onHold', 'completed', 'cancelled', 'archived'];
function readProjectStatus(project) {
  const raw = [project?.projectStatus, project?.ProjectStatus, project?.status, project?.Status]
    .find((value) => value !== null && value !== undefined && String(value).trim() !== '');
  return raw ?? '';
}
function classifyProjectStatus(value) {
  if (value === '' || value === null || value === undefined) return 'unreported';
  if (typeof value === 'number' || /^\d+$/.test(String(value))) return LIFECYCLE_BY_INDEX[Number(value)] || 'unreported';
  const normalized = String(value).toLowerCase().replace(/[\s_-]+/g, '');
  return LIFECYCLE.find((item) => item.id.toLowerCase() === normalized)?.id || 'unreported';
}
function projectHealthSummary(projects = []) {
  const result = { total: projects.length, reported: 0, ...Object.fromEntries(LIFECYCLE.map((item) => [item.id, 0])) };
  projects.forEach((project) => {
    const group = classifyProjectStatus(readProjectStatus(project));
    result[group] += 1;
    if (group !== 'unreported') result.reported += 1;
  });
  return result;
}
function healthGradient(health) {
  const parts = LIFECYCLE.map((item) => [item.color, health[item.id]]).filter(([, count]) => count > 0);
  if (!health.total || !parts.length) return 'conic-gradient(var(--st-ws-line) 0% 100%)';
  let cursor = 0;
  const stops = parts.map(([color, count]) => { const start = cursor; cursor += (count / health.total) * 100; return `${color} ${start.toFixed(2)}% ${cursor.toFixed(2)}%`; });
  return `conic-gradient(${stops.join(', ')})`;
}

const read = (value, camel, pascal) => value?.[camel] ?? value?.[pascal];
const compact = (value) => String(value ?? '').replace(/[\s_-]/g, '').toLowerCase();
function meetingPipeline(sources = []) {
  const notes = sources.filter((source) => compact(read(source, 'kind', 'Kind')) === 'meetingnotes');
  const count = (...statuses) => notes.filter((note) => statuses.includes(compact(read(note, 'status', 'Status')))).length;
  const dateOf = (note) => new Date(read(note, 'meetingAt', 'MeetingAt') || 0).getTime() || 0;
  return {
    total: notes.length,
    awaitingReview: count('awaitingreview'), failed: count('extractionfailed'), processing: count('processing', 'pendingextraction'), published: count('published'),
    recent: [...notes].sort((a, b) => dateOf(b) - dateOf(a)).slice(0, 5),
  };
}
function formatMeetingDate(value) {
  const date = value ? new Date(value) : null;
  return date && !Number.isNaN(date.getTime()) ? date.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' }) : 'Date not set';
}
const humanize = (value) => String(value ?? '').replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' ') || '—';

function numericValue(value) {
  if (value === null || value === undefined || value === '—' || value === '') return null;
  const parsed = typeof value === 'string' ? parseFloat(value) : Number(value); // "1000+" still scales the bar
  return Number.isFinite(parsed) && parsed >= 0 ? parsed : null;
}

export default function DashboardPage({ displayName, loading, failures, metrics, projects = [], knowledgeSources = [], integrations = {}, onNavigate, onRefresh, onOpenSource, meetingDataAvailable = true, projectDataAvailable = true, allowedViews }) {
  const knownMetrics = metrics.map((metric) => ({ ...metric, numeric: numericValue(metric.value) }));
  const maxCount = Math.max(1, ...knownMetrics.map((metric) => metric.numeric ?? 0));
  const dataState = loading ? 'Syncing workspace data' : failures?.length ? 'Some data is unavailable' : 'Workspace data is up to date';
  const projectHealth = projectHealthSummary(projects);
  const healthSegments = LIFECYCLE.filter((item) => projectHealth[item.id] > 0);
  const pipeline = meetingPipeline(knowledgeSources);
  const attention = pipeline.awaitingReview + pipeline.failed;

  return (
    <div className="st-page st-overview-page st-view-enter">
      <header className="st-page-heading st-overview-heading">
        <div>
          <span className="st-eyebrow">COMPANY WORKSPACE / OVERVIEW</span>
          <h1>Welcome back, {displayName}</h1>
          <p>Your workspace, organized in one place. Jump into any area when you need the full detail.</p>
        </div>
        <div className="st-page-heading__actions">
          <span className={`st-data-state ${loading ? 'is-loading' : failures?.length ? 'is-warning' : 'is-live'}`}><i/>{dataState}</span>
          <button type="button" className="st-page-action" onClick={onRefresh} disabled={loading}><Icon name="refresh" size={15}/>{loading ? 'Updating' : 'Refresh'}</button>
        </div>
      </header>

      <section className="st-overview-metrics" aria-label="Workspace statistics" data-loading={loading ? 'true' : 'false'}>
        {knownMetrics.map((metric, index) => (
          <article className={`st-overview-metric st-overview-metric--${metric.tone || 'blue'}`} key={metric.id}>
            <div className="st-overview-metric__top">
              <span className="st-overview-metric__icon"><Icon name={metric.icon} size={18}/></span>
              <span className="st-overview-metric__index">0{index + 1}</span>
            </div>
            <div className="st-overview-metric__body">
              <small>{metric.label}</small>
              <strong><AnimatedValue value={metric.value}/></strong>
              <em>{metric.caption}</em>
            </div>
            <div className="st-overview-metric__spark" aria-hidden="true"><span style={{ width: metric.numeric === null ? '0%' : `${Math.max(metric.numeric > 0 ? 3 : 0, (metric.numeric / maxCount) * 100)}%` }}/></div>
          </article>
        ))}
      </section>

      <section className="st-overview-insights" aria-label="Workspace data insights">
        <article className="st-overview-chart">
          <header className="st-overview-card-heading">
            <div><span className="st-section-label">LIVE WORKSPACE SNAPSHOT</span><h2>Workspace footprint</h2><p>Accessible records by area</p></div>
            <span className="st-overview-chart__badge"><i/> API counts</span>
          </header>
          <div className="st-overview-chart__rows">
            {knownMetrics.map((metric) => {
              const width = metric.numeric === null ? 0 : Math.max(metric.numeric > 0 ? 3 : 0, (metric.numeric / maxCount) * 100);
              return (
                <div className="st-overview-chart__row" key={metric.id}>
                  <span className="st-overview-chart__label"><Icon name={metric.icon} size={14}/>{metric.label.replace('ACCESSIBLE ', '').replace('KNOWLEDGE ', '')}</span>
                  <div className="st-overview-chart__track" role="img" aria-label={`${metric.label}: ${metric.value}`}><span className={`is-${metric.tone || 'blue'}`} style={{ width: `${width}%` }}/></div>
                  <strong>{metric.value}</strong>
                </div>
              );
            })}
          </div>
          <footer className="st-overview-chart__foot">Bars compare the current record counts. No historical or estimated values are shown.</footer>
        </article>

        <article className="st-overview-health st-project-health-card">
          <div className="st-overview-card-heading"><div><span className="st-section-label">PROJECT PORTFOLIO</span><h2>Project lifecycle</h2><p>Status distribution from accessible projects</p></div><Icon name="target" size={19}/></div>
          <div className="st-project-health-card__content">
            <div className="st-project-health-donut" style={{ '--project-health-gradient': healthGradient(projectHealth) }} role="img" aria-label={`${projectHealth.reported} projects have a reported status out of ${projectHealth.total}`}>
              <div><strong>{projectDataAvailable ? projectHealth.total : '—'}</strong><small>projects</small></div>
            </div>
            <div className="st-project-health-legend">
              {projectDataAvailable && healthSegments.map((segment) => <div className="st-project-health-legend__row" key={segment.id}><i style={{ background: segment.color }}/><span>{segment.label}</span><strong>{projectHealth[segment.id]}</strong></div>)}
              {!projectDataAvailable ? <p className="st-project-health-empty">Project data is unavailable or restricted.</p> : !projectHealth.total && <p className="st-project-health-empty">No accessible projects have been returned yet.</p>}
            </div>
          </div>
          <p className="st-overview-health__note">{loading ? 'Refreshing project status…' : !projectDataAvailable ? 'Project status is unavailable for this account.' : projectHealth.reported ? `${projectHealth.reported} of ${projectHealth.total} projects returned a status. Missing statuses are shown separately.` : projectHealth.total ? 'The projects endpoint did not return health or status fields yet. No health scores are being estimated.' : 'Project health will appear when accessible project records are available.'}</p>
        </article>
      </section>

      <section className="st-overview-ops" aria-label="Meeting notes and integrations">
        <article className="st-overview-chart st-ops-card">
          <header className="st-overview-card-heading">
            <div><span className="st-section-label">MEETING NOTES</span><h2>Review pipeline</h2><p>{!meetingDataAvailable ? 'Meeting data unavailable or restricted' : attention ? `${attention} ${attention === 1 ? 'note needs' : 'notes need'} your attention` : 'Nothing is waiting for review'}</p></div>
            <button type="button" className="st-page-action" onClick={() => onNavigate('meeting-notes')}>Open meeting notes <Icon name="arrow" size={14}/></button>
          </header>
          <div className="st-ops-stats">
            <div className={pipeline.awaitingReview ? 'is-attention' : ''}><strong>{loading || !meetingDataAvailable ? '—' : pipeline.awaitingReview}</strong><span>Awaiting review</span></div>
            <div className={pipeline.failed ? 'is-danger' : ''}><strong>{loading || !meetingDataAvailable ? '—' : pipeline.failed}</strong><span>Extraction failed</span></div>
            <div><strong>{loading || !meetingDataAvailable ? '—' : pipeline.processing}</strong><span>Processing</span></div>
            <div><strong>{loading || !meetingDataAvailable ? '—' : pipeline.published}</strong><span>Published</span></div>
          </div>
          <div className="st-ops-recent">
            <h3>Recent meetings</h3>
            {meetingDataAvailable && pipeline.recent.length ? pipeline.recent.map((note) => {
              const id = read(note, 'id', 'Id');
              return <button type="button" key={id} className="st-ops-recent__row" onClick={() => onOpenSource?.(note)}>
                <span><strong>{read(note, 'title', 'Title') || 'Untitled meeting'}</strong><small>{formatMeetingDate(read(note, 'meetingAt', 'MeetingAt'))} · {humanize(read(note, 'meetingMode', 'MeetingMode'))}</small></span>
                <em className="st-inline-status is-muted">{humanize(read(note, 'status', 'Status'))}</em>
              </button>;
            }) : <p className="st-ops-empty">{loading ? 'Loading meeting notes…' : !meetingDataAvailable ? 'Meeting records are unavailable.' : 'No meeting notes have been saved yet.'}</p>}
          </div>
        </article>
        <article className="st-overview-chart st-ops-card">
          <header className="st-overview-card-heading">
            <div><span className="st-section-label">CONNECTIONS</span><h2>Integrations</h2><p>Company-level connection state</p></div>
            <button type="button" className="st-page-action" onClick={() => onNavigate('integrations')}>Manage <Icon name="arrow" size={14}/></button>
          </header>
          <div className="st-ops-integrations">
            {[['Jira', integrations.jira], ['GitHub', integrations.github]].map(([name, state]) => {
              const value = state || 'Unavailable';
              const tone = value === 'Connected' ? 'is-good' : value === 'Suspended' || value === 'Unavailable' ? 'is-failed' : 'is-muted';
              return <div key={name} className="st-ops-integrations__row"><strong>{name}</strong><em className={`st-inline-status ${tone}`}>{loading ? 'Checking…' : value}</em></div>;
            })}
          </div>
          {integrations.jira === 'Restricted' || integrations.github === 'Restricted' ? <p className="st-ops-empty">Company connection status is visible to Admins. Your personal connections are under Integrations.</p> : null}
        </article>
      </section>

      <section className="st-overview-shortcuts" aria-label="Workspace sections">
        <div className="st-overview-section-heading"><div><span className="st-section-label">WORKSPACE MODULES</span><h2>Go to a section</h2></div><span>Open each area for its full tools and details</span></div>
        <div className="st-shortcut-grid">
          {shortcuts.filter(item => !allowedViews || allowedViews.includes(item.id)).map((item) => (
            <article className={`st-shortcut-card st-shortcut-card--${item.tone}`} key={item.id}>
              <span className="st-shortcut-card__icon"><Icon name={item.icon} size={19}/></span>
              <div className="st-shortcut-card__copy"><h3>{item.title}</h3><p>{item.description}</p></div>
              <button type="button" onClick={() => onNavigate(item.id)}>{item.action}<Icon name="arrow" size={14}/></button>
            </article>
          ))}
        </div>
      </section>
    </div>
  );
}
