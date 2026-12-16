import { pick, str, unwrap } from '../../lib/unwrap.js';
const fields = [ ['projects','Projects','Total'], ['employees','Team members','Total'], ['clients','Clients','Total'], ['tasks','Tasks','Total'], ['myTasks','My tasks','Total'], ['sprints','Sprints','Total'], ['gitHub','GitHub repositories','Repositories'] ];
const upper = key => key[0].toUpperCase() + key.slice(1);
export function normalizeDashboardStatistics(payload) {
  const data = unwrap(payload) || {};
  const base = { generatedAt: str(pick(data,'generatedAtUtc','GeneratedAtUtc')), partial: false, groups: {} };
  const metrics = [];
  for (const [key,label,field] of fields) {
    const group = pick(data,key,upper(key),...(key==='gitHub'?['github','Github']:[]));
    if (!group || typeof group !== 'object') continue;
    const state = str(pick(group,'state','State')).toLowerCase();
    const values = pick(group,'data','Data');
    if (state === 'forbidden') continue;
    base.groups[key] = { state, data: ['available','partial'].includes(state) && values && typeof values === 'object' ? values : null, reason: str(pick(group,'reason','Reason')) }; 
    const raw = pick(values,field[0].toLowerCase()+field.slice(1),field);
    const value = ['available','partial'].includes(state) && Number.isSafeInteger(raw) && raw >= 0 ? raw : '—';
    if (state === 'partial') base.partial = true;
    metrics.push({id:key,label,value,state,caption: state === 'partial' ? 'Partial · authorized data' : value === '—' ? 'Unavailable · check connection' : 'Backend-reported count'});
    if (key === 'gitHub' && value !== '—') for (const [f,l] of [['Commits','Commits'],['PullRequests','Pull requests']]) { const n = pick(values,f[0].toLowerCase()+f.slice(1),f); if (Number.isSafeInteger(n) && n >= 0) metrics.push({id:f,label:l,value:n,state,caption:state==='partial'?'Partial · authorized data':'Backend-reported count'}); }
  }
  if (metrics.length || fields.some(([key]) => pick(data,key,upper(key),...(key==='gitHub'?['github','Github']:[])))) return {...base,metrics};
  const declared=pick(data,'metrics','Metrics','cards','Cards');
  if (Array.isArray(declared)) return {...base,metrics:declared.filter(m=>str(pick(m,'state','State')).toLowerCase()!=='forbidden').map(m=>{const state=str(pick(m,'state','State')).toLowerCase();const raw=pick(m,'value','Value');return {id:str(pick(m,'key','Key','id','Id','label','Label')),label:str(pick(m,'label','Label','name','Name')),state,value:(!state||['available','partial'].includes(state))&&Number.isSafeInteger(raw)&&raw>=0?raw:'—',caption:str(pick(m,'caption','Caption','description','Description'))};}).filter(m=>m.id)};
  return {...base,metrics:[]};
}
