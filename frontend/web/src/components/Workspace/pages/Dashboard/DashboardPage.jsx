import JarvisHero from '../../../Jarvis/JarvisHero.jsx';
import WorkspaceIcon from '../../common/WorkspaceIcon.jsx';
import './dashboard-page.css';
const Icon = WorkspaceIcon;

const shortcuts = [
  { id: 'projects', icon: 'folder', title: 'Projects', description: 'Project portfolio and delivery records', action: 'Open projects', tone: 'blue' },
  { id: 'knowledge', icon: 'book', title: 'Knowledge sources', description: 'Documents, requirements and meeting notes', action: 'Explore knowledge', tone: 'mint' },
  { id: 'graph', icon: 'graph', title: 'Knowledge Graph', description: 'Connections across projects and knowledge', action: 'Explore graph', tone: 'violet' },
  { id: 'meetings', icon: 'calendar', title: 'Meeting AI', description: 'Meeting analysis and extracted evidence', action: 'Open Meeting AI', tone: 'amber' },
  { id: 'assistant', icon: 'spark', title: 'Jarvis', description: 'Ask questions across your workspace', action: 'Start a chat', tone: 'cyan' },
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

const countOf = (record, key) => {
  const value = read(record,key,key[0].toUpperCase()+key.slice(1));
  return Number.isSafeInteger(value) && value >= 0 ? value : null;
};
const groupRows = (value) => (Array.isArray(value) ? value : []).map(row => ({label: String(read(row,'key','Key') ?? 'Unspecified'), count: countOf(row,'count')})).filter(row=>row.count !== null).sort((a,b)=>b.count-a.count);
function PanelHeader({label,title,description,children}) { return <header className="st-overview-card-heading"><div><span className="st-section-label">{label}</span><h2>{title}</h2>{description && <p>{description}</p>}</div>{children}</header>; }
function Empty({children}) {return <div className="st-saas-empty"><Icon name="info" size={20}/><p>{children}</p></div>;}
function Navigate({view,allowed,onNavigate,children}) {return allowed(view) ? <button type="button" className="st-page-action" onClick={()=>onNavigate(view)}>{children}<Icon name="arrow" size={14}/></button> : null;}
function StatusChart({rows}) {
  const shown=rows.slice(0,6); const max=Math.max(1,...shown.map(row=>row.count));
  if(!shown.length || !rows.some(row=>row.count>0)) return <Empty>No categorized records returned.</Empty>;
  return <div className="jarvis-status-chart" role="group" aria-label="Task counts by status"><div className="jarvis-chart-grid" aria-hidden="true"/><div className="jarvis-chart-columns">{shown.map((row,i)=><div className="jarvis-chart-column" key={`${row.label}-${i}`} title={`${row.label}: ${row.count.toLocaleString()}`}><div className="jarvis-chart-track"><div className="jarvis-chart-bar" style={{'--bar-height':`${row.count/max*100}%`}}><strong>{row.count.toLocaleString()}</strong></div></div><span>{row.label}</span></div>)}</div>{rows.length>6&&<small>Six largest statuses</small>}</div>;
}
function Distribution({rows}) {
  const total=rows.reduce((sum,row)=>sum+row.count,0);
  return rows.length && total>0 ? <div className="st-saas-distribution">{rows.slice(0,6).map((row,i)=><div key={`${row.label}-${i}`}><div><span>{row.label}</span><strong>{row.count.toLocaleString()}</strong></div><div className="st-saas-bar"><span style={{width:`${row.count/total*100}%`}}/></div></div>)}{rows.length>6 && <small>Showing the six largest categories</small>}</div> : <Empty>No categorized records returned.</Empty>;
}
export default function DashboardPage({displayName,loading,failures,metrics=[],statistics,statisticsStatus,projects=[],knowledgeSources=[],integrations={},onNavigate,onRefresh,onOpenSource,meetingDataAvailable=true,projectDataAvailable=true,allowedViews}) {
  const allowed = id => !allowedViews || allowedViews.includes(id);
  const busy = loading || statisticsStatus === 'loading';
  const groups=statistics?.groups || {};
  const projectGroup=groups.projects;
  const serverProjects=projectGroup?.data;
  const localHealth=projectHealthSummary(projects);
  const serverHealth=serverProjects ? {total:countOf(serverProjects,'total'),inProgress:countOf(serverProjects,'active'),notStarted:countOf(serverProjects,'notStarted'),onHold:countOf(serverProjects,'onHold'),completed:countOf(serverProjects,'completed'),cancelled:countOf(serverProjects,'cancelled'),archived:countOf(serverProjects,'archived'),unreported:0}:null;
  const fullHealth=serverHealth && serverHealth.total !== null && LIFECYCLE.every(item=>serverHealth[item.id]!==null) && LIFECYCLE.reduce((sum,item)=>sum+serverHealth[item.id],0)===serverHealth.total;
  const health=fullHealth?serverHealth:localHealth;
  const healthAvailable=fullHealth||projectDataAvailable;
  const pipeline=meetingPipeline(knowledgeSources);
  const taskGroup=groups.tasks || groups.myTasks;
  const taskData=taskGroup?.data;
  const issueRows=groupRows(read(taskData,'byStatus','ByStatus'));
  const priorityRows=groupRows(read(taskData,'byPriority','ByPriority'));
  const visibleMetrics=metrics.filter(m=>m.state!=='forbidden');
  const validMetrics=visibleMetrics.filter(m=>numericValue(m.value)!==null);
  const timestamp=statistics?.generatedAt?new Date(statistics.generatedAt):null;
  const updated=timestamp&&!Number.isNaN(timestamp.getTime())?timestamp.toLocaleString():null;
  const state=busy?'Refreshing':statisticsStatus==='forbidden'?'Restricted':statisticsStatus==='error'||statisticsStatus==='notFound'?'Statistics unavailable':!validMetrics.length?'No statistics available':statistics?.partial||failures?.length||visibleMetrics.some(m=>numericValue(m.value)===null)?'Partial data':'Current snapshot';
  return <div className="st-page st-overview-page st-saas-overview st-view-enter">
    {allowed('assistant') ? <JarvisHero name={displayName} dashboard state="greeting">{['assistant','projects','meetings','graph'].filter(allowed).map(id=>{const item=shortcuts.find(entry=>entry.id===id);return <button type="button" className="st-page-action jarvis-hero-action" key={id} onClick={()=>onNavigate(id)}><Icon name={item.icon} size={16}/>{id==='assistant'?'Ask Jarvis':item.title}<Icon name="arrow" size={13}/></button>;})}</JarvisHero> : <header className="st-saas-heading"><span className="st-eyebrow">WORKSPACE / OVERVIEW</span><h1>Welcome back, {displayName}</h1></header>}
    <div className="st-saas-section-title jarvis-overview-heading"><div><h2>Workspace at a glance</h2><p>{updated?`Server snapshot · ${updated}`:'Permission-scoped metrics from SynTrace'}</p></div><div className="st-page-heading__actions"><span className={`st-data-state ${busy?'is-loading':state==='Current snapshot'?'is-live':'is-warning'}`} role="status"><i/>{state}</span><button className="st-page-action" type="button" disabled={busy} onClick={onRefresh}><Icon name="refresh" size={16}/>{busy?'Refreshing…':'Refresh'}</button></div></div>
    {visibleMetrics.length ? <section className="st-saas-kpis" aria-label="Key performance indicators">{visibleMetrics.map(metric=><article className={`st-saas-kpi st-saas-kpi--${metric.tone}`} key={metric.id}><div className="st-saas-kpi-top"><span className="st-saas-kpi-icon"><Icon name={metric.icon} size={19}/></span>{metric.view&&allowed(metric.view)&&<button type="button" className="st-saas-kpi-link" aria-label={`Open ${metric.label}`} onClick={()=>onNavigate(metric.view)}><Icon name="arrow" size={17}/></button>}</div><span className="st-saas-kpi-label">{metric.label}</span><strong>{typeof metric.value==='number'?metric.value.toLocaleString():metric.value??'—'}</strong><small>{metric.caption}</small></article>)}</section>:<section className="st-saas-notice" role="status"><Icon name="database" size={24}/><div><strong>{busy?'Loading workspace statistics':statisticsStatus==='forbidden'?'Statistics access is restricted':'Workspace statistics are not available yet'}</strong><p>{busy?'Retrieving the current authorized snapshot.':'Other workspace modules below use their own authorized records. Missing counts are not shown as zero.'}</p></div></section>}
    <section className="st-saas-grid" aria-label="Delivery overview">
      <article className="st-overview-chart st-saas-panel"><PanelHeader label="DELIVERY" title="Project portfolio" description={fullHealth?'Server-reported lifecycle distribution':'Status of the project records returned to this view'}><Navigate view="projects" allowed={allowed} onNavigate={onNavigate}>Projects</Navigate></PanelHeader>{healthAvailable&&health.total>0?<><div className="st-saas-portfolio"><div className="st-project-health-donut" style={{'--project-health-gradient':healthGradient(health)}} role="img" aria-label={`${health.total} projects`}><div><strong>{health.total}</strong><small>{fullHealth?'projects':'loaded projects'}</small></div></div><div className="st-project-health-legend">{LIFECYCLE.filter(item=>health[item.id]>0).map(item=><div className="st-project-health-legend__row" key={item.id}><i style={{background:item.color}}/><span>{item.label}</span><strong>{health[item.id]}</strong></div>)}</div></div><div className="st-saas-progress"><div><span>Completed</span><strong>{Math.round(health.completed/health.total*100)}%</strong></div><div className="st-saas-bar"><span style={{width:`${health.completed/health.total*100}%`}}/></div></div></>:<Empty>{healthAvailable?'No accessible projects have been returned.':'Project data is unavailable or restricted.'}</Empty>}</article>
      <article className="st-overview-chart st-saas-panel"><PanelHeader label="EXECUTION" title="Task status" description={taskGroup===groups.myTasks?'Your assigned work':'Authorized Jira task snapshot'}><Navigate view="tasks" allowed={allowed} onNavigate={onNavigate}>Tasks</Navigate></PanelHeader>{taskData?<><div className="st-saas-inline-stats">{[['total','Total'],['bugs','Bugs'],['overdue','Overdue']].map(([key,label])=><div key={key}><span>{label}</span><strong>{countOf(taskData,key)??'—'}</strong></div>)}</div><StatusChart rows={issueRows}/></>:<Empty>{taskGroup?'Task statistics unavailable. Check your Jira connection and sync.':'No task statistics available to this account.'}</Empty>}</article>
      <article className="st-overview-chart st-saas-panel jarvis-recent-panel"><PanelHeader label="WORKSPACE" title="Recent meeting records" description="Latest accessible meeting notes"><Navigate view="meeting-notes" allowed={allowed} onNavigate={onNavigate}>View all</Navigate></PanelHeader><div className="st-ops-recent"><h3>Recent records</h3>{meetingDataAvailable&&pipeline.recent.length?pipeline.recent.map((note,i)=><button type="button" className="st-ops-recent__row" key={read(note,'id','Id')??i} disabled={!allowed('meeting-notes')} onClick={()=>onOpenSource?.(note)}><span><strong>{read(note,'title','Title')||'Untitled meeting'}</strong><small>{formatMeetingDate(read(note,'meetingAt','MeetingAt'))}</small></span><em className="st-inline-status is-muted">{humanize(read(note,'status','Status'))}</em></button>):<p className="st-ops-empty">{loading?'Loading meeting notes…':meetingDataAvailable?'No meeting notes returned.':'Meeting records are unavailable or restricted.'}</p>}</div></article>
    </section>
    <section className="st-saas-grid jarvis-secondary-grid" aria-label="Knowledge and integrations">
      <article className="st-overview-chart st-saas-panel"><PanelHeader label="KNOWLEDGE" title="Meeting review" description="Status of the meeting notes returned to this view"><Navigate view="meeting-notes" allowed={allowed} onNavigate={onNavigate}>Meeting notes</Navigate></PanelHeader><div className="st-ops-stats">{[['awaitingReview','Awaiting review'],['failed','Extraction failed'],['processing','Processing'],['published','Published']].map(([key,label])=><div key={key} className={pipeline[key]&&key==='failed'?'is-danger':pipeline[key]&&key==='awaitingReview'?'is-attention':''}><strong>{!meetingDataAvailable||loading?'—':pipeline[key]}</strong><span>{label}</span></div>)}</div></article>
      {allowed('graph') && <article className="st-overview-chart st-saas-panel jarvis-graph-panel"><PanelHeader label="KNOWLEDGE" title="Knowledge graph" description="Explore relationships across workspace records"><Navigate view="graph" allowed={allowed} onNavigate={onNavigate}>Explore graph</Navigate></PanelHeader><div className="jarvis-graph-illustration" aria-hidden="true"><svg viewBox="0 0 440 118"><path d="M110 25 Q180 25 220 59 T330 25 M110 95 Q180 95 220 59 T330 95 M220 59 H360"/><circle cx="220" cy="59" r="25"/></svg><span className="node node-projects">Projects</span><span className="node node-docs">Documents</span><span className="node node-tasks">Tasks</span><span className="node node-req">Requirements</span><span className="node node-people">People</span><span className="graph-core"><Icon name="graph" size={24}/></span></div></article>}
      {priorityRows.length>0&&<article className="st-overview-chart st-saas-panel"><PanelHeader label="EXECUTION" title="Task priority" description="Current issue priority distribution"/><Distribution rows={priorityRows}/></article>}
      <article className="st-overview-chart st-saas-panel"><PanelHeader label="CONNECTED WORKSPACE" title="Integrations" description="Company connection status"><Navigate view="integrations" allowed={allowed} onNavigate={onNavigate}>Manage</Navigate></PanelHeader><div className="st-ops-integrations">{[['Jira',integrations.jira],['GitHub',integrations.github]].map(([name,value])=><div className="st-ops-integrations__row" key={name}><span className="st-saas-integration-icon"><Icon name="plug" size={18}/></span><strong>{name}</strong><em className={`st-inline-status ${value==='Connected'?'is-good':'is-muted'}`}>{loading?'Checking…':value||'Unavailable'}</em></div>)}</div><p className="st-ops-empty">Connection status is separate from synchronization and data availability.</p></article>
    </section>
    <section className="st-overview-shortcuts" aria-label="Quick actions"><div className="st-saas-section-title"><div><h2>Quick access</h2><p>Continue working in your available modules.</p></div></div><div className="st-shortcut-grid">{shortcuts.filter(item=>allowed(item.id)).map(item=><button type="button" className={`st-shortcut-card st-saas-shortcut st-shortcut-card--${item.tone}`} key={item.id} onClick={()=>onNavigate(item.id)}><span className="st-shortcut-card__icon"><Icon name={item.icon} size={19}/></span><span className="st-shortcut-card__copy"><strong>{item.title}</strong><small>{item.description}</small></span><Icon name="arrow" size={15}/></button>)}</div></section>
  </div>;
}
