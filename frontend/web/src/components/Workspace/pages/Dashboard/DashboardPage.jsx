import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
import './dashboard-page.css';
const Icon = WorkspaceIcon;

const shortcuts = [
  { id: 'projects', icon: 'folder', title: 'Projects', description: 'Project portfolio and delivery records', action: 'Open projects', tone: 'blue' },
  { id: 'knowledge', icon: 'book', title: 'Knowledge sources', description: 'Documents, requirements and meeting notes', action: 'Explore knowledge', tone: 'mint' },
  { id: 'graph', icon: 'graph', title: 'Knowledge Graph', description: 'Connections across projects and knowledge', action: 'Explore graph', tone: 'violet' },
  { id: 'meetings', icon: 'calendar', title: 'Meeting AI', description: 'Meeting analysis and extracted evidence', action: 'Open Meeting AI', tone: 'amber' },
  { id: 'assistant', icon: 'spark', title: 'AI Assistant', description: 'Ask questions across your workspace', action: 'Start a chat', tone: 'cyan' },
  { id: 'integrations', icon: 'plug', title: 'Integrations', description: 'Manage Jira and GitHub connections', action: 'Manage links', tone: 'slate' },
];

function numericValue(value) {
  if (value === null || value === undefined || value === '—' || value === '') return null;
  const parsed = Number(value);
  return Number.isFinite(parsed) && parsed >= 0 ? parsed : null;
}

export default function DashboardPage({ displayName, loading, failures, metrics, onNavigate, onRefresh }) {
  const knownMetrics = metrics.map((metric) => ({ ...metric, numeric: numericValue(metric.value) }));
  const maxCount = Math.max(1, ...knownMetrics.map((metric) => metric.numeric ?? 0));
  const availableCount = knownMetrics.filter((metric) => metric.numeric !== null).length;
  const dataState = loading ? 'Syncing workspace data' : failures?.length ? 'Some data is unavailable' : 'Workspace data is up to date';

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

      <section className="st-overview-metrics" aria-label="Workspace statistics">
        {knownMetrics.map((metric, index) => (
          <article className={`st-overview-metric st-overview-metric--${metric.tone || 'blue'}`} key={metric.id}>
            <div className="st-overview-metric__top">
              <span className="st-overview-metric__icon"><Icon name={metric.icon} size={18}/></span>
              <span className="st-overview-metric__index">0{index + 1}</span>
            </div>
            <div className="st-overview-metric__body">
              <small>{metric.label}</small>
              <strong>{metric.value}</strong>
              <em>{metric.caption}</em>
            </div>
            <div className="st-overview-metric__spark" aria-hidden="true"><span style={{ width: metric.numeric === null ? '0%' : `${Math.max(7, (metric.numeric / maxCount) * 100)}%` }}/></div>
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

        <article className="st-overview-health">
          <div className="st-overview-card-heading"><div><span className="st-section-label">DATA AVAILABILITY</span><h2>Workspace coverage</h2><p>Live counts returned by the API</p></div><Icon name="target" size={19}/></div>
          <div className="st-overview-health__summary"><strong>{availableCount}<span> / {knownMetrics.length}</span></strong><small>areas reporting data</small></div>
          <div className="st-overview-health__segments" aria-label={`${availableCount} of ${knownMetrics.length} data areas reporting`}>
            {knownMetrics.map((metric) => <span key={metric.id} className={metric.numeric === null ? 'is-missing' : 'is-ready'} title={`${metric.label}: ${metric.numeric === null ? 'Unavailable' : 'Available'}`}/>) }
          </div>
          <p className="st-overview-health__note">{loading ? 'Refreshing the workspace snapshot…' : failures?.length ? 'Some workspace endpoints did not return data. Unavailable counts are left blank.' : availableCount === knownMetrics.length ? 'All workspace areas are reporting a live count.' : 'Unavailable areas are marked clearly instead of showing estimated numbers.'}</p>
        </article>
      </section>

      <section className="st-overview-shortcuts" aria-label="Workspace sections">
        <div className="st-overview-section-heading"><div><span className="st-section-label">WORKSPACE MODULES</span><h2>Go to a section</h2></div><span>Open each area for its full tools and details</span></div>
        <div className="st-shortcut-grid">
          {shortcuts.map((item) => (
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
