import { useState } from 'react';
import { usePermissions } from '../../../../../context/PermissionsContext.jsx';
import { PK, sourceCapabilities } from '../../../../../config/permissionKeys.js';
function read(value, camel, pascal) { return value?.[camel] ?? value?.[pascal]; }
function statusText(value) { if (!value) return 'Unknown'; return String(value).replace(/([a-z])([A-Z])/g, '$1 $2').replaceAll('_', ' '); }
const GROUPS = [
  { kind: 'requirement', label: 'Requirements' },
  { kind: 'decision', label: 'Decisions' },
  { kind: 'actionItem', label: 'Action items' },
  { kind: 'blocker', label: 'Blockers' },
  { kind: 'openQuestion', label: 'Open questions' },
];

function LinkProjectSection({ source, projects, onLinkProject, disabled }) {
  const [projectId, setProjectId] = useState('');
  const [busy, setBusy] = useState(false);
  const clientId = String(read(source, 'clientId', 'ClientId') ?? '');
  const linked = read(source, 'projectId', 'ProjectId');
  if (linked || !onLinkProject) return null;
  const options = projects.filter((project) => String(read(project, 'clientId', 'ClientId') ?? '') === clientId);
  return <section className="st-meeting-detail-section"><div className="st-meeting-detail-section__heading"><div><strong>Project</strong><span>This note is only linked to the client. Attach it to one of the client&apos;s projects; publishing under the project requires a new review.</span></div></div>
    {options.length ? <div className="st-dialog__row"><label>Project<select value={projectId} onChange={(event) => setProjectId(event.target.value)} disabled={disabled || busy}><option value="">Choose a project</option>{options.map((project) => { const id = String(read(project, 'projectId', 'ProjectId') ?? ''); return <option key={id} value={id}>{read(project, 'projectName', 'ProjectName') || id}</option>; })}</select></label><button type="button" className="st-dialog__submit" disabled={!projectId || disabled || busy} onClick={async () => { setBusy(true); try { await onLinkProject(projectId); } finally { setBusy(false); } }}>{busy ? 'Linking…' : 'Link project'}</button></div> : <p className="st-dialog__hint">This client has no projects yet. Create one first.</p>}
  </section>;
}

export default function KnowledgeSourceDetailDialog({ meetingDetail, meetingDetailLoading, meetingDetailError, canReviewMeetingNotes, meetingEvidenceDecisions, setMeetingEvidenceDecisions, meetingReviewing, meetingRetrying, meetingDeleting = false, onClose, onRefresh, onNewVersion, onDelete, onReview, onRetry, projects = [], clients = [], onLinkProject }) {
  const source = meetingDetail?.source || meetingDetail?.Source || meetingDetail || {};
  const evidence = meetingDetail?.evidence || meetingDetail?.Evidence || [];
  const status = read(source, 'status', 'Status');
  // Actions follow the permissions of the source's module (Meetings, Documentation or Requirements); the API still answers 403/404.
  const { can } = usePermissions();
  const caps = sourceCapabilities(can, read(source, 'kind', 'Kind') || 'MeetingNotes');
  const canRetry = caps.canEdit && String(status || '').toLowerCase() === 'extractionfailed';
  const canReview = caps.canApprove && String(status || '').toLowerCase() === 'awaitingreview' && evidence.length > 0;
  const canLinkProject = can(PK.Clients.AccessUnlinkedKnowledge);
  const sourceText = meetingDetail?.sourceText ?? meetingDetail?.SourceText ?? '';
  const fileName = meetingDetail?.fileName ?? meetingDetail?.FileName;
  const nameFor = (items, idKeys, nameKeys, id) => {
    if (!id) return '';
    const match = items.find((item) => idKeys.some((key) => String(item?.[key] ?? '') === String(id)));
    return match ? nameKeys.map((key) => match[key]).find(Boolean) || '' : '';
  };
  const clientName = nameFor(clients, ['clientId', 'ClientId', 'id', 'Id'], ['clientName', 'ClientName', 'name', 'Name'], read(source, 'clientId', 'ClientId'));
  const projectName = nameFor(projects, ['projectId', 'ProjectId', 'id', 'Id'], ['projectName', 'ProjectName', 'name', 'Name'], read(source, 'projectId', 'ProjectId'));
  const groups = GROUPS.map((group) => ({ ...group, items: evidence.filter((item) => String(read(item, 'kind', 'Kind') || '').toLowerCase() === group.kind.toLowerCase()) })).filter((group) => group.items.length);
  const knownIds = new Set(groups.flatMap((group) => group.items.map((item) => read(item, 'id', 'Id'))));
  const otherEvidence = evidence.filter((item) => !knownIds.has(read(item, 'id', 'Id')));
  if (otherEvidence.length) groups.push({ kind: 'other', label: 'Other insights', items: otherEvidence });

  return <div className="st-dialog-backdrop" role="presentation"><section className="st-dialog st-meeting-detail-dialog st-meeting-record-dialog" role="dialog" aria-modal="true" aria-labelledby="st-meeting-detail-title">
    <header className="st-dialog__header"><div><span className="st-section-label">SAVED MEETING RECORD</span><h2 id="st-meeting-detail-title">{read(source, 'title', 'Title') || 'Meeting note'}</h2><p>Original meeting source, AI extraction and publication status.</p></div><button type="button" className="st-dialog__close" onClick={onClose} disabled={meetingDeleting} aria-label="Close">×</button></header>
    <div className="st-dialog__form">
      <div className="st-meeting-detail-toolbar"><span className={`st-inline-status ${String(status || '').toLowerCase() === 'published' ? 'is-good' : String(status || '').toLowerCase() === 'processing' ? 'is-processing' : String(status || '').toLowerCase() === 'extractionfailed' ? 'is-failed' : 'is-muted'}`}>{statusText(status)}</span><button type="button" className="st-page-action" onClick={onRefresh} disabled={meetingDetailLoading || meetingDeleting}>↻ Refresh</button></div>
      {meetingDetailLoading ? <div className="st-chat-loading">Loading meeting note…</div> : meetingDetailError ? <div className="st-dialog__error" role="alert">{meetingDetailError}</div> : <>
        <div className="st-meeting-detail-meta"><span>Version: {read(source, 'version', 'Version') ?? '—'}</span><span>Published: {read(source, 'publishedVersion', 'PublishedVersion') ? `v${read(source, 'publishedVersion', 'PublishedVersion')}` : 'Not published'}</span>{clientName ? <span>Client: {clientName}</span> : null}{projectName ? <span>Project: {projectName}</span> : null}<span>Mode: {statusText(read(source, 'meetingMode', 'MeetingMode') || '—')}</span><span>Input: {statusText(read(source, 'meetingSourceType', 'MeetingSourceType') || 'Unspecified')}</span><span>Date: {read(source, 'meetingAt', 'MeetingAt') ? new Date(read(source, 'meetingAt', 'MeetingAt')).toLocaleString() : 'Unavailable'}</span>{fileName ? <span>File: {fileName}</span> : null}{meetingDetail.failureCode || meetingDetail.FailureCode ? <span>Failure: {meetingDetail.failureCode || meetingDetail.FailureCode}</span> : null}</div>
        <section className="st-meeting-detail-section"><div className="st-meeting-detail-section__heading"><div><strong>Original meeting content</strong><span>This is the source text stored for this version.</span></div><span>{sourceText.length.toLocaleString()} characters</span></div><textarea readOnly rows="8" value={sourceText} placeholder="No source text was returned for this meeting version."/></section>
        <section className="st-meeting-detail-section"><div className="st-meeting-detail-section__heading"><div><strong>Extracted insights</strong><span>Evidence is grouped by the type returned from AI extraction.</span></div><span>{evidence.length} items</span></div>
          {groups.length ? <div className="st-meeting-evidence-groups">{groups.map((group) => <div className="st-meeting-evidence-group" key={group.kind}><h3>{group.label}<span>{group.items.length}</span></h3>{group.items.map((item) => { const id = read(item, 'id', 'Id'); const decision = read(item, 'decision', 'Decision'); return <article key={id}><div className="st-meeting-evidence-card__top"><span>{statusText(decision || 'Pending')}</span>{canReview && <label><input type="checkbox" checked={Boolean(meetingEvidenceDecisions[id])} onChange={(event) => setMeetingEvidenceDecisions((current) => ({ ...current, [id]: event.target.checked }))}/> Approve</label>}</div><p>{read(item, 'text', 'Text') || 'No evidence text returned.'}</p><blockquote>{read(item, 'quote', 'Quote') ? `“${read(item, 'quote', 'Quote')}”` : 'No source quote returned.'}</blockquote></article>; })}</div>)}</div> : <p className="st-dialog__hint">No extracted evidence is available yet. When processing finishes, refresh this record to load the results.</p>}
        </section>
      </>}
      {!meetingDetailLoading && !meetingDetailError && <LinkProjectSection source={source} projects={projects} onLinkProject={canLinkProject ? onLinkProject : null} disabled={meetingDeleting}/>}
      <footer className="st-dialog__footer st-meeting-record-actions"><button type="button" className="st-dialog__cancel" onClick={onClose} disabled={meetingDeleting}>Close</button>{caps.canDelete && <button type="button" className="st-dialog__cancel st-meeting-delete" onClick={onDelete} disabled={meetingDeleting || meetingDetailLoading}>{meetingDeleting ? 'Withdrawing…' : 'Withdraw note'}</button>}{caps.canEdit && <button type="button" className="st-dialog__cancel" onClick={onNewVersion} disabled={meetingDeleting || meetingDetailLoading}>New version</button>}{canRetry && <button type="button" className="st-dialog__submit" disabled={meetingRetrying || meetingDetailLoading || meetingDeleting} onClick={onRetry}>{meetingRetrying ? 'Retrying…' : 'Retry extraction'}</button>}{canReview && <button type="button" className="st-dialog__submit" disabled={meetingReviewing || meetingDetailLoading || meetingDeleting || !evidence.some((item) => meetingEvidenceDecisions[read(item, 'id', 'Id')])} onClick={onReview}>{meetingReviewing ? 'Publishing…' : 'Publish approved evidence'}</button>}</footer>
    </div>
  </section></div>;
}
