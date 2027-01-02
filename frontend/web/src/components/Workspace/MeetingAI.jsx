import WorkspaceIcon from './common/WorkspaceIcon.jsx';
import MeetingPdfPageLink from './MeetingPdfPageLink.jsx';
import MeetingPublicationPanel from '../../features/publication/MeetingPublicationPanel.jsx';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  assistLiveMeeting, createAIMeeting, deleteAIMeeting, deleteLiveMeeting,
  downloadAIMeetingPdf, downloadOriginalAIMeetingPdf, editProjectRequirement, endLiveMeeting, getAIMeeting,
  getAIMeetingDocument, getMeetingPermissions, getProjectOpenQuestions,
  getProjectRequirementHistory, listAIMeetings, 
  retryAIMeeting, reviewAIMeeting, reviewMeetingDraft, rewriteAIMeetingDocument, saveAIMeetingDocument,
  startLiveMeeting, wrapUpLiveMeeting,
} from '../../services/meetingAIService.js';
import './meeting-ai.css';

const field = (obj, ...keys) => keys.map((key) => obj?.[key]).find((value) => value !== undefined && value !== null);
const messageOf = (error, fallback) => error?.data?.detail || error?.data?.message || error?.message || fallback;
// Meeting Gateway scopes meetings by SynTrace ProjectId, not by the connected Jira project key.
const projectKeyOf = (project) => String(field(project, 'projectId', 'ProjectId', 'id', 'Id') || '').trim();
const projectNameOf = (project) => field(project, 'projectName', 'ProjectName', 'name', 'Name') || projectKeyOf(project);
const pretty = (value) => String(value || '').replace(/_/g, ' ').replace(/([a-z])([A-Z])/g, '$1 $2');
const rowsOf = (value, key) => {
  let data = value;
  for (let depth = 0; depth < 3; depth += 1) {
    const nested = data?.data ?? data?.result ?? data?.payload;
    if (!nested || nested === data) break;
    data = nested;
  }
  if (Array.isArray(data)) return data;
  const pascalKey = key ? key[0].toUpperCase() + key.slice(1) : '';
  for (const candidate of [key, pascalKey, 'items', 'Items', 'results', 'Results']) {
    if (Array.isArray(data?.[candidate])) return data[candidate];
  }
  return [];
};
const localDate = () => { const now = new Date(); return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`; };
const localDateTime = () => `${localDate()}T${String(new Date().getHours()).padStart(2, '0')}:${String(new Date().getMinutes()).padStart(2, '0')}`;
const itemKinds = [
  ['requirement', 'Requirements'], ['decision', 'Decisions'], ['action_item', 'Action items'],
  ['blocker', 'Blockers'], ['open_question', 'Open questions'],
];
const statusOptions = [
  ['all', 'All statuses'], ['processing', 'Processing'], ['pending_review', 'Pending review'],
  ['approved', 'Approved'], ['failed', 'Failed'],
];

const PDF_MAX_BYTES = 10 * 1024 * 1024;
const PDF_MAX_PAGES = 100;

async function inspectPdf(file) {
  if (!file || file.size < 8) throw new Error('The selected file is empty or too small to be a valid PDF.');
  if (file.size > PDF_MAX_BYTES) throw new Error('PDF_TOO_LARGE');
  const bytes = new Uint8Array(await file.arrayBuffer());
  const header = new TextDecoder('latin1').decode(bytes.slice(0, 8));
  if (!header.startsWith('%PDF-')) throw new Error('PDF_INVALID');
  const raw = new TextDecoder('latin1').decode(bytes);
  if (/\/Encrypt\b/.test(raw)) throw new Error('PDF_ENCRYPTED');
  if (!raw.includes('%%EOF')) throw new Error('PDF_CORRUPT');
  // Best-effort page count for ordinary PDFs. The AI service remains authoritative
  // for PDFs using compressed object streams and for scanned-page classification.
  const pageMatches = raw.match(/\/Type\s*\/Page\b/g);
  const pageCount = pageMatches?.length || null;
  if (pageCount && pageCount > PDF_MAX_PAGES) throw new Error('PDF_TOO_MANY_PAGES');
  return { pageCount };
}

function pdfErrorMessage(error) {
  const code = String(error?.message || error || '').toUpperCase();
  if (code.includes('PDF_TOO_LARGE')) return 'The PDF exceeds the 10 MiB upload limit.';
  if (code.includes('PDF_TOO_MANY_PAGES') || code.includes('PAGE LIMIT')) return 'The PDF exceeds the 100-page limit.';
  if (code.includes('SCANNED') && (code.includes('LIMIT') || code.includes('12'))) return 'The PDF exceeds the limit of 12 scanned pages. Reduce the number of scanned pages and try again.';
  if (code.includes('PDF_ENCRYPTED') || code.includes('PASSWORD')) return 'This PDF is password-protected or encrypted. Remove its protection and choose it again.';
  if (code.includes('PDF_CORRUPT') || code.includes('INVALIDPDF') || code.includes('PDF_INVALID')) return 'This PDF appears to be corrupt or invalid. Please export or save a new copy and try again.';
  if (code.includes('NO_READABLE_TEXT') || code.includes('NO_TEXT') || code.includes('NO TEXT') || code.includes('UNREADABLE')) return 'No readable content was found in this PDF. Check that its pages are clear and try again.';
  return error?.message || 'The PDF could not be processed. Please choose another PDF.';
}

function fileToBase64(file) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(new Error('The selected PDF could not be read.'));
    reader.onload = () => resolve(String(reader.result || '').split(',')[1] || '');
    reader.readAsDataURL(file);
  });
}

function Stat({ value, label }) {
  return <div className="mai-stat"><strong>{value}</strong><span>{label}</span></div>;
}

function StatePill({ value }) {
  const state = String(value || 'unknown').toLowerCase();
  return <span className={`mai-status mai-status--${state.replace(/[^a-z_]/g, '')}`}>{pretty(state)}</span>;
}

function TextList({ values, empty = 'None recorded.' }) {
  if (!values?.length) return <small>{empty}</small>;
  return <ul>{values.map((value, index) => <li key={index}>{typeof value === 'string' ? value : (value?.criterion || value?.text || value?.title || JSON.stringify(value))}{value?.quote && <small> · Evidence: {value.quote}</small>}{value?.lines?.length > 0 && <small> · Lines {value.lines.join(', ')}</small>}</li>)}</ul>;
}

function DraftEditor({ draft, busy, canEdit, canApprove, onClose, onSave, onApprove }) {
  const [title, setTitle] = useState(draft.title || '');
  const [description, setDescription] = useState(draft.description || '');
  const [acceptance, setAcceptance] = useState((draft.acceptance || []).map((item) => typeof item === 'string' ? item : item?.text || item?.criterion || '').join('\n'));
  const [subtasks, setSubtasks] = useState((draft.subtasks || []).map((item) => typeof item === 'string'
    ? { title: item, tag: '', assignee: '' }
    : { title: item?.title || '', tag: item?.tag || '', assignee: item?.assignee || '' }));
  const fields = () => ({
    title: title.trim(),
    description,
    acceptance: acceptance.split('\n').map((item) => item.trim()).filter(Boolean),
    subtasks: subtasks.filter((item) => item.title.trim()).map((item) => ({
      title: item.title.trim(), tag: item.tag.trim() || null, assignee: item.assignee.trim() || null,
    })),
  });
  const acceptanceItems = acceptance.split('\n').map((item) => item.trim()).filter(Boolean);
  const valid = Boolean(title.trim()) && description.length <= 4000 && acceptanceItems.length <= 50 && acceptanceItems.every((item) => item.length <= 255) && subtasks.length <= 50 && subtasks.every((item) => item.title.length <= 255 && item.tag.length <= 255 && item.assignee.length <= 255);
  return (
    <div className="mai-draft-editor-overlay" role="presentation">
      <form className="mai-draft-editor" role="dialog" aria-modal="true" aria-labelledby="mai-draft-editor-title" onSubmit={(event) => { event.preventDefault(); if (valid && canEdit) onSave(fields()); }}>
        <header><div><span className="mai-step">REVISIONED DRAFT REVIEW</span><h2 id="mai-draft-editor-title">Edit Jira draft</h2><p>Every save or approval is checked against the current server revision.</p></div><button type="button" className="mai-secondary" onClick={onClose} aria-label="Close editor">×</button></header>
        <label>Title<input value={title} onChange={(event) => setTitle(event.target.value)} maxLength={255} required/></label>
        <label>Description<textarea rows={5} maxLength={4000} value={description} onChange={(event) => setDescription(event.target.value)}/></label>
        <label>Acceptance criteria <small>One criterion per line</small><textarea rows={4} maxLength={12750} value={acceptance} onChange={(event) => setAcceptance(event.target.value)}/></label>
        <section className="mai-draft-editor-subtasks"><div><strong>Subtasks</strong><small>Empty tag/assignee keeps the existing value; blank subtask titles remove that subtask.</small><button type="button" className="mai-secondary" onClick={() => setSubtasks((current) => current.length < 50 ? [...current, { title: '', tag: '', assignee: '' }] : current)} disabled={subtasks.length >= 50}>Add subtask</button></div>
          {subtasks.map((item, index) => <div className="mai-draft-editor-subtask" key={index}>
            <label>Title<input maxLength={255} value={item.title} onChange={(event) => setSubtasks((current) => current.map((row, i) => i === index ? { ...row, title: event.target.value } : row))}/></label>
            <label>Tag<input maxLength={255} value={item.tag} onChange={(event) => setSubtasks((current) => current.map((row, i) => i === index ? { ...row, tag: event.target.value } : row))}/></label>
            <label>Suggested assignee<input maxLength={255} value={item.assignee} onChange={(event) => setSubtasks((current) => current.map((row, i) => i === index ? { ...row, assignee: event.target.value } : row))}/></label>
            <button type="button" className="mai-danger" onClick={() => setSubtasks((current) => current.filter((_, i) => i !== index))}>Remove</button>
          </div>)}
        </section>
        <footer>
          {canEdit && <button type="submit" className="mai-secondary" disabled={busy || !valid}>Save draft</button>}
          {canApprove && <button type="button" className="mai-primary" disabled={busy || !valid} onClick={() => onApprove(fields())}>Save & approve draft</button>}
        </footer>
      </form>
    </div>
  );
}

export default function MeetingAI({ projects = [], onBack, initialSourceId = '' }) {
  const projectOptions = useMemo(() => projects.map((project) => ({
    key: projectKeyOf(project), name: projectNameOf(project),
  })).filter((item) => item.key), [projects]);

  const [permissions, setPermissions] = useState(null);
  const [permissionError, setPermissionError] = useState(null);
  const [loadingPermissions, setLoadingPermissions] = useState(true);
  const [view, setView] = useState('analyze');
  const [evidenceFilter, setEvidenceFilter] = useState('all');
  const [evidenceQuery, setEvidenceQuery] = useState('');
  const [permissionAttempt, setPermissionAttempt] = useState(0);
  const listRequest = useRef(0);
  const memoryRequest = useRef(0);
  const analysisRequest = useRef(0);
  const [projectKey, setProjectKey] = useState(projectOptions[0]?.key || '');
  const [sourceType, setSourceType] = useState('online');
  const [title, setTitle] = useState('');
  const [meetingDate, setMeetingDate] = useState(localDateTime());
  const [text, setText] = useState('');
  const [pdf, setPdf] = useState(null);
  const [pdfKind, setPdfKind] = useState('transcript');
  const [pdfPageCount, setPdfPageCount] = useState(null);
  const [pdfInputKey, setPdfInputKey] = useState(0);
  const pdfInputRef = useRef(null);
  const [inspectingPdf, setInspectingPdf] = useState(false);
  const [glossary, setGlossary] = useState('');
  const [linkedSourceId, setLinkedSourceId] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [meeting, setMeeting] = useState(null);
  const [documentText, setDocumentText] = useState('');
  const [documentDirty, setDocumentDirty] = useState(false);
  const [rewritePrompt, setRewritePrompt] = useState('');
  const [rewritePart, setRewritePart] = useState('');
  const [rewriteWarnings, setRewriteWarnings] = useState([]);
  const [busy, setBusy] = useState('');
  const [publishingDraft, setPublishingDraft] = useState(null);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const [decisions, setDecisions] = useState({});
  const [editingDraft, setEditingDraft] = useState(null);
  const [jiraLinks, setJiraLinks] = useState({});

  const [meetingRows, setMeetingRows] = useState([]);
  const [meetingStatus, setMeetingStatus] = useState('all');
  const [loadingMeetings, setLoadingMeetings] = useState(false);
  const [historyRows, setHistoryRows] = useState([]);
  const [openQuestions, setOpenQuestions] = useState([]);
  const [historyQuery, setHistoryQuery] = useState('');
  const [loadingMemory, setLoadingMemory] = useState(false);
  const [editingRequirement, setEditingRequirement] = useState({});

  const [liveTitle, setLiveTitle] = useState('');
  const [liveSession, setLiveSession] = useState(null);
  const [liveTranscript, setLiveTranscript] = useState('');
  const [liveQuestion, setLiveQuestion] = useState('');
  const [liveSuggestions, setLiveSuggestions] = useState([]);
  const [liveAnswer, setLiveAnswer] = useState(null);
  const [wrapSuggestions, setWrapSuggestions] = useState([]);
  const [nextMeetingPrompts, setNextMeetingPrompts] = useState([]);
  const [dismissedSuggestions, setDismissedSuggestions] = useState([]);

  const pollRef = useRef(null);
  const currentProject = projectOptions.find((project) => project.key === projectKey);

  useEffect(() => {
    if (!projectKey && projectOptions[0]) setProjectKey(projectOptions[0].key);
  }, [projectKey, projectOptions]);

  useEffect(() => {
    let alive = true;
    setLoadingPermissions(true); setPermissionError(null);
    getMeetingPermissions()
      .then((result) => { if (alive) setPermissions(Array.isArray(result?.permissions) ? result.permissions : []); })
      .catch((err) => { if (alive) setPermissionError({ message: messageOf(err, 'Meeting AI permissions could not be loaded.'), status: err?.status }); })
      .finally(() => { if (alive) setLoadingPermissions(false); });
    return () => { alive = false; };
  }, [permissionAttempt]);

  const has = useCallback((permission) => Boolean(permissions?.includes(permission)), [permissions]);
  const canCreate = has('Meetings.Create') && has('Meetings.ReadPending');
  const canReadApproved = has('Meetings.ReadApproved');
  const canReadPending = has('Meetings.ReadPending');
  const canApprove = has('Meetings.Approve') && canReadPending;
  const canEdit = has('Meetings.Edit') && canReadPending;
  const canEditRequirement = has('Meetings.Edit') && canReadApproved;
  const canEditDraft = has('Meetings.Edit') && canReadApproved;
  const canApproveDraft = has('Meetings.Approve') && canReadApproved;
  const canRewrite = canEdit && has('Meetings.UseAgent');
  const canExport = canReadApproved && has('Meetings.ExportPdf');
  const canDelete = has('Meetings.Delete');
  const canViewOriginal = has('Meetings.ExportPdf') && (meeting?.status === 'approved' ? canReadApproved : canReadPending);
  const canPublish = canReadApproved && has('Meetings.PublishJiraTasks');
  const canManageLive = has('Meetings.ManageLiveSessions');
  const items = useMemo(() => meeting?.items || [], [meeting?.items]);
  const counts = useMemo(() => Object.fromEntries(itemKinds.map(([kind]) => [kind, items.filter((item) => item.type === kind).length])), [items]);

  const refreshMeeting = useCallback(async (id) => {
    const requestVersion = ++analysisRequest.current;
    let next;
    try { next = await getAIMeeting(id); }
    catch (err) {
      if (analysisRequest.current === requestVersion && [401,403,404].includes(err?.status)) { setMeeting(null); setDocumentText(''); setDocumentDirty(false); }
      throw err;
    }
    if (analysisRequest.current !== requestVersion) return;
    if (next?.sourceId !== id || String(next.projectKey || '').toLowerCase() !== projectKey.toLowerCase() ||
        !(next.status === 'approved' ? canReadApproved : canReadPending)) {
      setMeeting(null); setDocumentText(''); setDocumentDirty(false);
      throw new Error('Meeting details are unavailable for the current project or account.');
    }
    setMeeting(next);
    if (next?.status === 'pending_review' || next?.status === 'approved') {
      try {
        const doc = await getAIMeetingDocument(id);
        if (analysisRequest.current === requestVersion) { setDocumentText(String(field(doc, 'text', 'document', 'content') || '')); setDocumentDirty(false); }
      } catch { /* Evidence review remains available when no document can be generated. */ }
    }
    return next;
  }, [projectKey, canReadApproved, canReadPending]);

  useEffect(() => {
    if (!initialSourceId || !projectKey || loadingPermissions || (!canReadPending && !canReadApproved)) return undefined;
    let current = true;
    setBusy('opening-review');
    getAIMeeting(initialSourceId).then(async (result) => {
      if (!current) return;
      if (result?.sourceId !== initialSourceId || result.projectKey?.toLowerCase() !== projectKey.toLowerCase() ||
          !(result.status === 'approved' ? canReadApproved : canReadPending)) {
        setError('This review is unavailable for the current project or account.');
        return;
      }
      setMeeting(result);
      if (['pending_review', 'approved'].includes(result.status)) {
        try {
          const doc = await getAIMeetingDocument(initialSourceId);
          if (current) setDocumentText(String(field(doc, 'text', 'document', 'content') || ''));
        } catch { /* Item review can continue without a generated document. */ }
      }
    }).catch((err) => { if (current) setError(messageOf(err, 'Could not open this meeting review.')); })
      .finally(() => { if (current) setBusy(''); });
    return () => { current = false; };
  }, [initialSourceId, projectKey, loadingPermissions, canReadPending, canReadApproved]);

  useEffect(() => {
    if (!meeting?.sourceId || meeting.status !== 'processing') return undefined;
    let active = true, inFlight = false;
    const tick = async () => {
      if (!active || inFlight) return;
      inFlight = true;
      try { await refreshMeeting(meeting.sourceId); }
      catch (err) { if (active) setError(messageOf(err, 'Meeting status could not be refreshed.')); }
      finally { inFlight = false; }
    };
    pollRef.current = window.setInterval(tick, 3500);
    return () => { active = false; window.clearInterval(pollRef.current); };
  }, [meeting?.sourceId, meeting?.status, refreshMeeting]);

  const refreshMeetingList = useCallback(async () => {
    if (!projectKey) return;
    if (!canReadApproved && !canReadPending) { setMeetingRows([]); return; }
    const requestVersion = ++listRequest.current;
    setLoadingMeetings(true);
    try {
      const response = await listAIMeetings(projectKey, meetingStatus === 'all' ? '' : meetingStatus);
      const visible = rowsOf(response, 'meetings').filter((row) => row.status === 'approved' ? canReadApproved : canReadPending);
      if (requestVersion === listRequest.current) setMeetingRows(visible);
    } catch (err) { if (requestVersion === listRequest.current) setError(messageOf(err, 'Project meetings could not be loaded.')); }
    finally { if (requestVersion === listRequest.current) setLoadingMeetings(false); }
  }, [projectKey, meetingStatus, canReadApproved, canReadPending]);

  useEffect(() => {
    if (view === 'meetings') refreshMeetingList();
  }, [view, refreshMeetingList]);

  const refreshProjectMemory = useCallback(async () => {
    if (!projectKey || !canReadApproved) return;
    const requestVersion = ++memoryRequest.current;
    setLoadingMemory(true);
    try {
      const [history, questions] = await Promise.all([
        getProjectRequirementHistory(projectKey, historyQuery), getProjectOpenQuestions(projectKey),
      ]);
      if (requestVersion === memoryRequest.current) { setHistoryRows(rowsOf(history, 'requirements')); setOpenQuestions(rowsOf(questions, 'openQuestions')); }
    } catch (err) { if (requestVersion === memoryRequest.current) setError(messageOf(err, 'Project memory could not be loaded.')); }
    finally { if (requestVersion === memoryRequest.current) setLoadingMemory(false); }
  }, [projectKey, historyQuery, canReadApproved]);

  useEffect(() => {
    if (view === 'memory') refreshProjectMemory();
  }, [view, refreshProjectMemory]);

  const resetMeeting = () => {
    analysisRequest.current += 1; setEvidenceFilter('all'); setEvidenceQuery('');
    setMeeting(null); setDocumentText(''); setDocumentDirty(false); setRewritePrompt(''); setRewritePart(''); setRewriteWarnings([]); setDecisions({}); setEditingDraft(null);
    setJiraLinks({}); setLinkedSourceId(''); setText(''); setPdf(null); setPdfKind('transcript'); setPdfPageCount(null); setPdfInputKey((value) => value + 1); setTitle(''); setGlossary('');
    setSourceType('online'); setMeetingDate(localDateTime());
    setNextMeetingPrompts([]); setWrapSuggestions([]);
    setError(''); setNotice('');
  };

  const handleSubmit = async (event) => {
    event.preventDefault();
    setError(''); setNotice('');
    if (!canCreate) return setError('Your role needs Meetings.Create and Meetings.ReadPending to submit a meeting.');
    if (!projectKey) return setError('Choose one of your accessible SynTrace projects.');
    if (sourceType === 'pdf' && !pdf) return setError('Choose a PDF file to analyze.');
    if (sourceType === 'pdf' && pdf.size > PDF_MAX_BYTES) return setError('The PDF exceeds the 10 MiB upload limit.');
    if (sourceType !== 'pdf' && !text.trim()) return setError('Paste the transcript or meeting notes before starting analysis.');
    const terms = glossary.split(/[\n,،]/).map((part) => part.trim()).filter(Boolean);
    if (terms.length > 200 || terms.some((term) => term.length > 60)) return setError('The glossary supports up to 200 terms, each up to 60 characters.');
    setSubmitting(true);
    try {
      if (sourceType === 'pdf') await inspectPdf(pdf);
      const payload = {
        projectKey, sourceType, title: title.trim() || null,
        meetingDate: meetingDate ? meetingDate.slice(0, 10) : null,
        text: sourceType === 'pdf' ? null : text,
        pdfBase64: sourceType === 'pdf' ? await fileToBase64(pdf) : null,
        ...(sourceType === 'pdf' ? { pdfKind, sourceType: 'pdf' } : {}),
        glossary: terms, linkedSourceId: linkedSourceId || null,
      };
      const created = await createAIMeeting(payload);
      setMeeting(created); setDecisions({}); setEditingDraft(null); setJiraLinks({});
      setDocumentText(''); setDocumentDirty(false); setRewriteWarnings([]); setView('analyze');
      setNotice(linkedSourceId ? 'Correction submitted and linked to the approved meeting.' : 'Meeting submitted. SynTrace is analyzing it now.');
      if (created?.sourceId) await refreshMeeting(created.sourceId);
    } catch (err) {
      const detail = messageOf(err, 'The meeting could not be submitted.');
      const normalized = String(detail).toLowerCase();
      if (sourceType === 'pdf' && /encrypt|password|corrupt|invalid pdf|no readable text|no text|unreadable|page limit|scanned page|10 mib|10 mb|too large/.test(normalized)) {
        setError(pdfErrorMessage(detail));
        return;
      }
      setError(err?.status === 503 && (normalized.includes('meeting contract') || normalized.includes('ai service'))
        ? `${detail} Ask your administrator to check that the API and AI service are on compatible versions and Meeting AI is enabled.`
        : detail);
    }
    finally { setSubmitting(false); }
  };

  const handleReview = async () => {
    if (!meeting?.sourceId) return;
    const approve = Object.entries(decisions).filter(([, value]) => value === 'approve').map(([id]) => id);
    const remove = Object.entries(decisions).filter(([, value]) => value === 'delete').map(([id]) => id);
    const hasConfirmedLinks = Object.values(jiraLinks).some((values) => Array.isArray(values) && values.some(Boolean));
    // The AI service's review_source accepts proposals, then draft_accepted generates
    // their drafts. Rejecting a proposal without a draft here deadlocked final approval.
    if (!approve.length && !remove.length && !hasConfirmedLinks && items.length > 0) {
      return setError('Choose an evidence item decision or confirm a Jira link before saving the meeting review.');
    }
    if (!items.length && !window.confirm('The AI returned no review items. Approve this empty analysis and finish the meeting review?')) return;
    if (documentDirty) return setError('Save or discard document changes before reviewing evidence.');
    setBusy('review'); setError('');
    try {
      const links = Object.fromEntries(Object.entries(jiraLinks)
        .map(([id, values]) => [id, (Array.isArray(values) ? values : []).filter(Boolean)])
        .filter(([, values]) => values.length));
      const result = await reviewAIMeeting(meeting.sourceId, { approve, remove, links });
      setDecisions({}); setJiraLinks({});
      if (result?.status === 'approved' && !canReadApproved) {
        resetMeeting(); setView('meetings'); setNotice('Evidence review saved. Approved details require Meetings.ReadApproved.'); return;
      }
      setMeeting(result);
      setNotice(result?.status === 'approved' ? 'Meeting approved and its accepted evidence was sent to project memory.' : 'Evidence review decisions were saved. Jira draft approval remains a separate revisioned action.');
      if (result?.sourceId) await refreshMeeting(result.sourceId);
    } catch (err) { setError(messageOf(err, 'Meeting review could not be saved.')); }
    finally { setBusy(''); }
  };

  const handleDraftReview = async (draft, action, fields = null) => {
    if (!meeting?.sourceId || !draft?.id) return;
    const expectedRevision = Number(draft.revision ?? draft.Revision);
    if (!Number.isInteger(expectedRevision) || expectedRevision < 0) {
      return setError('This draft has no valid server revision. Refresh the meeting before reviewing it.');
    }
    setBusy(`draft:${draft.id}`); setError('');
    try {
      await reviewMeetingDraft(meeting.sourceId, draft.id, {
        expectedRevision,
        action,
        ...(fields || {}),
      });
      setEditingDraft(null);
      await refreshMeeting(meeting.sourceId);
      setNotice(action === 'approve' ? 'Jira draft approved at its current revision.' : 'Jira draft saved with a new server revision.');
    } catch (err) {
      if (err?.status === 409) {
        await refreshMeeting(meeting.sourceId);
        setError('The draft changed on the server (409). The latest meeting was reloaded; review the new revision before trying again.');
      } else {
        setError(messageOf(err, 'The Jira draft review could not be saved.'));
      }
    } finally { setBusy(''); }
  };

  const handleRetry = async (sourceId) => {
    setBusy(`retry:${sourceId}`); setError('');
    try {
      const result = await retryAIMeeting(sourceId);
      setMeeting(result); setDecisions({}); setEditingDraft(null); setView('analyze'); setNotice('Retry started using the meeting source already stored by the AI service.');
      await refreshMeeting(sourceId);
      setView('analyze');
    } catch (err) { setError(messageOf(err, 'This meeting could not be retried. Only failed meetings can be retried.')); }
    finally { setBusy(''); }
  };

  const handleDelete = async (sourceId) => {
    if (!window.confirm('Delete this meeting and remove its evidence from project memory?')) return;
    setBusy(`delete:${sourceId}`); setError('');
    try {
      await deleteAIMeeting(sourceId);
      setMeetingRows((current) => current.filter((row) => row.sourceId !== sourceId));
      if (meeting?.sourceId === sourceId) resetMeeting();
      setNotice('Meeting deleted. Its requirement-memory changes are replayed by the AI service.');
    } catch (err) { setError(messageOf(err, 'Meeting could not be deleted.')); }
    finally { setBusy(''); }
  };

  const handleSaveDocument = async () => {
    setBusy('save'); setError('');
    try {
      await saveAIMeetingDocument(meeting.sourceId, documentText);
      await refreshMeeting(meeting.sourceId);
      setDocumentDirty(false); setNotice('Document saved; its changed, added and removed lines were synchronized to the review items.');
    } catch (err) { setError(messageOf(err, 'Document could not be saved.')); }
    finally { setBusy(''); }
  };

  const handleRewrite = async () => {
    if (!rewritePrompt.trim() || !canRewrite) return;
    setBusy('rewrite'); setError('');
    try {
      const result = await rewriteAIMeetingDocument(meeting.sourceId, rewritePrompt.trim(), rewritePart.trim() || null);
      const proposal = field(result, 'proposal', 'text', 'document');
      if (typeof proposal !== 'string' || !proposal.trim()) throw new Error('The AI did not return a rewrite proposal. Your saved meeting document was not changed.');
      setDocumentText(proposal); setDocumentDirty(true); setRewritePrompt('');
      setRewriteWarnings(Array.isArray(result?.warnings) ? result.warnings : []);
      setNotice('AI rewrite proposal is ready for review. It is not applied to meeting items until you save it.');
    } catch (err) { setError(messageOf(err, 'AI rewrite could not be completed.')); }
    finally { setBusy(''); }
  };

  const handlePdf = async () => {
    setBusy('pdf'); setError('');
    try { await downloadAIMeetingPdf(meeting.sourceId); }
    catch (err) { setError(messageOf(err, 'PDF export is unavailable.')); }
    finally { setBusy(''); }
  };

  const handleOriginalPdf = async () => {
    if (!canViewOriginal || !meeting?.sourceId) return;
    setBusy('original-pdf'); setError('');
    try { await downloadOriginalAIMeetingPdf(meeting.sourceId); }
    catch (err) { setError(messageOf(err, 'Original PDF could not be downloaded.')); }
    finally { setBusy(''); }
  };

  const openMeeting = async (sourceId) => {
    setBusy(`open:${sourceId}`); setError('');
    try { await refreshMeeting(sourceId); setDecisions({}); setEditingDraft(null); setJiraLinks({}); setRewritePrompt(''); setRewritePart(''); setRewriteWarnings([]); setView('analyze'); }
    catch (err) { setError(messageOf(err, 'Meeting details could not be loaded.')); }
    finally { setBusy(''); }
  };

  const handleSaveRequirement = async (id) => {
    const nextText = (editingRequirement[id] || '').trim();
    if (!nextText) return setError('Requirement text cannot be empty.');
    setBusy(`requirement:${id}`); setError('');
    try {
      await editProjectRequirement(id, nextText);
      setEditingRequirement((current) => { const copy = { ...current }; delete copy[id]; return copy; });
      await refreshProjectMemory(); setNotice('Requirement updated. Its edit is recorded in the lifecycle history.');
    } catch (err) { setError(messageOf(err, 'Requirement could not be updated.')); }
    finally { setBusy(''); }
  };

  const handleStartLive = async (event) => {
    event.preventDefault();
    if (!canManageLive) return setError('Your role needs Meetings.ManageLiveSessions to use the live assistant.');
    setBusy('live-start'); setError('');
    try {
      const session = await startLiveMeeting(projectKey, liveTitle.trim() || null);
      setLiveSession(session); setLiveSuggestions(session?.suggestions || []); setWrapSuggestions([]); setNextMeetingPrompts([]);
      setLiveAnswer(null); setDismissedSuggestions([]); setLiveTranscript(''); setLiveQuestion('');
      setNotice('Live assistant started. Nothing is added to project memory or Jira until the meeting is sent for review and approved.');
    } catch (err) { setError(messageOf(err, 'Live assistant could not be started.')); }
    finally { setBusy(''); }
  };

  const handleLiveAssist = async () => {
    if (!liveSession?.sessionId) return;
    if (!liveTranscript.trim() && !liveQuestion.trim()) return setError('Paste the transcript so far or ask a project question.');
    setBusy('live-assist'); setError('');
    try {
      const result = await assistLiveMeeting(liveSession.sessionId, {
        transcript: liveTranscript, question: liveQuestion.trim() || null, dismiss: dismissedSuggestions,
      });
      const known = new Set(liveSuggestions.map((suggestion) => suggestion.id));
      setLiveSuggestions((current) => [
        ...current,
        ...(result?.suggestions || []).filter((suggestion) => !known.has(suggestion.id) && !dismissedSuggestions.includes(suggestion.id)),
      ]);
      setLiveAnswer(result?.answer || null); setLiveQuestion('');
    } catch (err) { setError(messageOf(err, 'Live suggestions could not be generated.')); }
    finally { setBusy(''); }
  };

  const handleWrapUp = async () => {
    if (!liveSession?.sessionId || !liveTranscript.trim()) return setError('Paste the meeting transcript before the wrap-up check.');
    setBusy('live-wrap'); setError('');
    try {
      const result = await wrapUpLiveMeeting(liveSession.sessionId, liveTranscript);
      setWrapSuggestions(result?.suggestions || []);
      setNotice('Wrap-up check completed. Review any remaining questions before ending the meeting.');
    } catch (err) { setError(messageOf(err, 'The live meeting wrap-up could not be completed.')); }
    finally { setBusy(''); }
  };

  const handleEndLive = async (sendForReview) => {
    if (!liveSession?.sessionId) return;
    if (sendForReview && (!liveTranscript.trim() || !canCreate)) return setError('Sending a transcript requires text plus Meetings.Create and Meetings.ReadPending.');
    const confirmed = window.confirm(sendForReview
      ? 'End the live session and submit this transcript as an online meeting for review?'
      : 'End the live session without sending its transcript for review?');
    if (!confirmed) return;
    setBusy('live-end'); setError('');
    try {
      const result = await endLiveMeeting(liveSession.sessionId, {
        transcript: sendForReview ? liveTranscript : null,
        meetingDate: sendForReview ? localDate() : null,
      });
      setLiveSession(null); setLiveTranscript(''); setLiveSuggestions([]); setWrapSuggestions([]); setNextMeetingPrompts([]); setLiveAnswer(null);
      if (result?.sourceId) {
        setProjectKey(result.projectKey || projectKey);
        await refreshMeeting(result.sourceId); setView('analyze');
        setNotice('Live meeting ended. Its transcript was submitted and is waiting for the normal evidence review.');
      } else {
        setNotice('Live meeting ended. Open questions and items not asked are shown below for the next meeting.');
      }
      const nextPrompts = [
        ...(result?.nextMeeting?.notAsked || []).map((item) => ({ ...item, kind: item.kind || 'ask_client', id: item.id || `next-${item.text}` })),
        ...(result?.nextMeeting?.openQuestions || []).map((item) => ({ ...item, kind: 'open_question', id: item.id || `question-${item.text}` })),
      ];
      setWrapSuggestions(nextPrompts); setNextMeetingPrompts(nextPrompts);
    } catch (err) { setError(messageOf(err, 'The live session could not be ended.')); }
    finally { setBusy(''); }
  };

  const handleDeleteLive = async () => {
    if (!liveSession?.sessionId || !window.confirm('Delete this live session? Its transcript will not be submitted.')) return;
    setBusy('live-delete'); setError('');
    try {
      await deleteLiveMeeting(liveSession.sessionId); setLiveSession(null); setLiveTranscript('');
      setLiveSuggestions([]); setWrapSuggestions([]); setNextMeetingPrompts([]); setNotice('Live session deleted.');
    } catch (err) { setError(messageOf(err, 'Live session could not be deleted.')); }
    finally { setBusy(''); }
  };

  // Publication is a durable, step-by-step workflow (see features/publication). The old one-shot publish is gone.
  const handlePublishDraft = (draft) => {
    if (!meeting?.sourceId || !canPublish) return;
    const owningItem = items.find((item) => (item.drafts || []).some((entry) => entry.id === draft.id));
    if (draft.stale || owningItem?.needsReview || draft.status !== 'approved' || meeting.status !== 'approved') {
      return setError('This Jira draft is not safe to publish. The meeting, requirement and draft must all be approved, and the draft must be current.');
    }
    setError(''); setPublishingDraft(draft);
  };

  const dismissLiveSuggestion = (id) => {
    setDismissedSuggestions((current) => [...new Set([...current, id])]);
    setLiveSuggestions((current) => current.filter((suggestion) => suggestion.id !== id));
  };

  const goToCorrection = (row) => {
    if (!canCreate) return setError('Correction requires Meetings.Create and Meetings.ReadPending.');
    resetMeeting(); setSourceType('note'); setLinkedSourceId(row.sourceId); setProjectKey(row.projectKey || projectKey);
    setTitle(`Correction: ${row.title || 'Meeting'}`); setView('analyze');
    setNotice('This new source will be linked to the approved meeting. It will not overwrite the original.');
  };

  const controlsLocked = Boolean(busy || submitting || inspectingPdf || publishingDraft || editingDraft);
  const filteredItems = items.filter(item => (evidenceFilter === 'all' || (evidenceFilter === 'pending' ? item.status !== 'approved' : item.type === evidenceFilter)) &&
    (!evidenceQuery || String(item.text || '').toLowerCase().includes(evidenceQuery.toLowerCase()) || String(item.evidence || '').toLowerCase().includes(evidenceQuery.toLowerCase())));
  const changeProject = (nextProject) => {
    if (liveSession || controlsLocked || nextProject === projectKey) return;
    listRequest.current += 1; memoryRequest.current += 1; resetMeeting();
    setHistoryRows([]); setOpenQuestions([]); setMeetingRows([]); setEditingRequirement({});
    setLoadingMeetings(false); setLoadingMemory(false); setHistoryQuery(''); setProjectKey(nextProject);
  };
  const sections = [
    ['analyze', 'Analysis', 'spark'], ['meetings', 'Meeting history', 'calendar'],
    ['memory', 'Project memory', 'database'], ['live', 'Transcript assistant', 'chat'],
  ];
  return (
    <main className="mai-page st-view-enter">
      {publishingDraft && meeting?.sourceId && <MeetingPublicationPanel meetingId={meeting.sourceId} draft={publishingDraft} onClose={() => setPublishingDraft(null)} onChanged={() => refreshMeeting(meeting.sourceId)}/>}
      <header className="mai-heading">
        <div>
          <div className="mai-breadcrumb"><button type="button" onClick={onBack}>{initialSourceId ? 'Back to meeting' : 'Workspace'}</button><span>/</span><strong>Meeting AI</strong></div>
          <h1>Meeting AI</h1>
          <p>Turn meeting evidence into reviewed requirements, decisions and actions.</p>
        </div>
        <div className="mai-heading-actions">
          
          <button type="button" className="mai-primary" disabled={controlsLocked} onClick={() => { resetMeeting(); setView('analyze'); }}><WorkspaceIcon name="plus" size={17}/> New analysis</button>
        </div>
      </header>

      {permissionError && <div className="mai-alert mai-alert--warning"><strong>{permissionError.status === 404 || permissionError.status === 503 ? 'Meeting API is not deployed or enabled yet.' : permissionError.status === 403 ? 'Meeting permissions could not be read for this account.' : 'Could not connect to the Meeting API.'}</strong><span>{permissionError.message}</span><small>The authenticated /api/meetings contract must be deployed and enabled in the backend.</small><button type="button" className="mai-secondary" disabled={loadingPermissions} onClick={() => setPermissionAttempt(v => v + 1)}>Retry permissions</button></div>}
      {error && <div className="mai-alert mai-alert--error" role="alert">{error}</div>}
      {notice && <div className="mai-alert mai-alert--success" role="status">{notice}</div>}

      <div className="mai-navigation"><nav className="mai-nav" aria-label="Meeting AI sections">
        {sections.map(([id, label, icon]) => <button key={id} type="button" aria-pressed={view === id} className={view === id ? 'is-active' : ''} onClick={() => { setView(id); setError(''); }}><WorkspaceIcon name={icon}/>{label}</button>)}
      </nav><label className="mai-project-switch">Project
        <select value={projectKey} disabled={Boolean(liveSession) || controlsLocked || Boolean(initialSourceId)} onChange={(event) => changeProject(event.target.value)}>
          {projectOptions.length === 0 && <option value="">No project available</option>}
          {projectOptions.map((project) => <option key={project.key} value={project.key}>{project.name}</option>)}
        </select>
      </label></div>

      {view === 'analyze' && <>
        {meeting && <section className="mai-stats">
          <Stat value={items.length || '—'} label="Extracted items"/>
          <Stat value={counts.requirement || 0} label="Requirements"/>
          <Stat value={counts.action_item || 0} label="Action items"/>
          <Stat value={meeting?.rejectedItems ?? '—'} label="Evidence rejected"/>
        </section>}
        <div className="mai-layout">
          <section className="mai-main-card">
            {!meeting ? <>
              <div className="mai-card-heading"><div><h2>{linkedSourceId ? 'Add a meeting correction' : 'Analyze a meeting'}</h2><p>{linkedSourceId ? 'This correction is a new source linked to an approved meeting. The original record stays intact.' : 'Submit notes, a transcript or a PDF. Arabic and English scanned pages are supported.'}</p></div></div>
              {linkedSourceId && <div className="mai-link-banner">Linked to approved meeting <code>{linkedSourceId}</code><button type="button" onClick={() => setLinkedSourceId('')}>Remove link</button></div>}
              <form className="mai-form" onSubmit={handleSubmit}>
                <label className="mai-source-label">Meeting source</label><div className="mai-source-tabs" role="group" aria-label="Meeting source type">
                  {[['online','Online meeting','chat','Transcript from a call'],['offline','Offline meeting','users','In-person discussion'],['note','Written notes','edit','Meeting notes'],['pdf','PDF document','book','Document or transcript']].map(([value, label, icon, detail]) => <button key={value} type="button" className={sourceType === value ? 'is-active' : ''} aria-pressed={sourceType === value} onClick={() => setSourceType(value)}><WorkspaceIcon name={icon} size={22}/><strong>{label}</strong><small>{detail}</small></button>)}
                </div>
                <div className="mai-form-grid">
                  <label>Meeting title<input value={title} onChange={(event) => setTitle(event.target.value)} maxLength={300} placeholder="e.g. Sprint requirements review"/></label>
                  <label>Meeting date<input type="date" value={meetingDate.slice(0,10)} onChange={(event) => setMeetingDate(event.target.value)}/></label>
                  {sourceType === 'pdf' ? <div className="mai-full mai-pdf-upload">
                    <label>PDF type
                      <select value={pdfKind} onChange={(event) => setPdfKind(event.target.value)}>
                        <option value="transcript">Meeting Transcript</option>
                        <option value="client_document">Client Document (BRD, SRS, Requirements)</option>
                      </select>
                    </label>
                    <label className="mai-file-drop"><input ref={pdfInputRef} key={pdfInputKey} type="file" accept="application/pdf,.pdf" onChange={async (event) => {
                      const selected = event.target.files?.[0];
                      if (!selected) return;
                      setError(''); setPdf(null); setPdfPageCount(null); setInspectingPdf(true);
                      try {
                        const metadata = await inspectPdf(selected);
                        setPdf(selected); setPdfPageCount(metadata.pageCount);
                      } catch (validationError) { setError(pdfErrorMessage(validationError)); event.target.value = ''; }
                      finally { setInspectingPdf(false); }
                    }}/><span className="mai-file-icon">↥</span><strong>{inspectingPdf ? 'Checking PDF…' : (pdf?.name || 'Choose a PDF file')}</strong><small>PDF only · maximum 10 MiB · maximum 100 pages · maximum 12 scanned pages</small></label>
                    {pdf && <div className="mai-pdf-file-row"><span>{pdfPageCount ? `${pdfPageCount} pages detected` : 'Page count will be verified during processing'} · {(pdf.size / (1024 * 1024)).toFixed(2)} MiB</span><div><button type="button" className="mai-secondary" onClick={() => { if (pdfInputRef.current) pdfInputRef.current.value = ''; pdfInputRef.current?.click(); }}>Replace</button><button type="button" className="mai-secondary" onClick={() => { setPdf(null); setPdfPageCount(null); setPdfInputKey((value) => value + 1); }}>Remove</button></div></div>}
                    <p className="mai-inline-hint">Scanned Arabic and English PDFs are supported. The AI service verifies the 12-scanned-page limit and extracts the text.</p>
                  </div> : <label className="mai-full">Transcript or meeting notes<textarea dir="auto" rows={5} value={text} onChange={(event) => setText(event.target.value)} maxLength={400000} placeholder="Paste the transcript or notes here. Arabic and English can be mixed…"/></label>}
                  <details className="mai-full mai-advanced"><summary>Project glossary (optional)</summary><label>Terms · comma or line separated<input value={glossary} onChange={(event) => setGlossary(event.target.value)} placeholder="Product names, acronyms, client terminology…"/></label></details>
                </div>
                {!projectOptions.length && <p className="mai-inline-warning">No accessible SynTrace ProjectId values were returned for this account. Ask an administrator to assign you to a project.</p>}
                {loadingPermissions && <p className="mai-inline-hint">Checking meeting permissions…</p>}
                {permissions && !canCreate && <p className="mai-inline-warning">Your role needs both Meetings.Create and Meetings.ReadPending to submit a meeting.</p>}
                <div className="mai-form-footer"><span>{sourceType === "pdf" ? (pdf ? pdf.name : "No file selected") : `${text.length.toLocaleString()} characters`}</span><button className="mai-primary" type="submit" disabled={submitting || inspectingPdf || loadingPermissions || !canCreate || !projectKey}>{submitting ? 'Submitting…' : linkedSourceId ? 'Submit correction' : 'Analyze meeting'} <b>→</b></button></div>
              </form>
            </> : <>
              <div className="mai-card-heading"><div><h2>{meeting.title || 'Meeting analysis'}</h2><p>{currentProject?.name || meeting.projectKey} · {meeting.meetingDate ? new Date(meeting.meetingDate).toLocaleString() : 'Date not supplied'}</p><details className="mai-source-id"><summary>Record details</summary>Source ID: {meeting.sourceId}{meeting.linkedSourceId ? ` · Correction of ${meeting.linkedSourceId}` : ''}</details></div><StatePill value={meeting.status}/></div>
              {nextMeetingPrompts.length > 0 && <section className="mai-wrap-up"><strong>Carry forward to the next meeting</strong><div className="mai-live-suggestions">{nextMeetingPrompts.map((prompt) => <article key={prompt.id}><StatePill value={prompt.kind}/><p>{prompt.text}</p></article>)}</div></section>}
          {meeting.status === 'processing' && <div className="mai-processing"><span className="mai-spinner"/><div><strong>Analyzing the conversation</strong><p>Extracting requirements, decisions, risks and evidence. This view refreshes automatically.</p></div></div>}
              {meeting.status === 'failed' && <div className="mai-inline-warning">{meeting.error || meeting.analysisError || 'Analysis failed.'}{canCreate ? ' Use Retry to process the stored source again.' : ' Check the service and ask an administrator for retry permission.'}<button type="button" className="mai-secondary" onClick={() => handleRetry(meeting.sourceId)} disabled={!canCreate || busy === `retry:${meeting.sourceId}`}>{busy === `retry:${meeting.sourceId}` ? 'Retrying…' : 'Retry same meeting'}</button></div>}
              {meeting.analysisError && <div className="mai-alert mai-alert--warning"><strong>Analysis note</strong><span>{meeting.analysisError}</span></div>}
              {meeting.sourceType === 'pdf' && <section className="mai-pdf-processing" aria-label="PDF extraction details">
                <div><span>PDF type</span><strong>{(meeting.pdfKind || pdfKind) === 'client_document' ? 'Client Document' : (meeting.pdfKind || pdfKind) === 'transcript' ? 'Meeting Transcript' : pretty(meeting.pdfKind || pdfKind || 'PDF')}</strong></div>
                {Number.isFinite(meeting.pageCount) && <div><span>Pages</span><strong>{meeting.pageCount}</strong></div>}
                {Number.isFinite(meeting.ocrPages) && <div><span>OCR pages</span><strong>{meeting.ocrPages}</strong></div>}
                {canViewOriginal && Number.isFinite(meeting.pageCount) && meeting.pageCount > 0 && <MeetingPdfPageLink meeting={meeting} initial={1}>View original PDF</MeetingPdfPageLink>}
                {canViewOriginal && <button type="button" className="mai-secondary" disabled={busy === "original-pdf"} onClick={handleOriginalPdf}>{busy === "original-pdf" ? "Downloading…" : "Download original PDF"}</button>}
                {Number.isFinite(meeting.unreadablePages) && <div><span>Unreadable pages</span><strong>{meeting.unreadablePages}</strong></div>}
                {(meeting.ocrPages > 0 || meeting.unreadablePages > 0) && <p className="mai-alert mai-alert--warning"><strong>Review OCR-extracted content before relying on it.</strong><span>OCR may misread text, especially in scanned pages. Verify the extracted evidence against the original PDF.</span></p>}
                {meeting.unreadablePageNumbers?.length > 0 && <small>Pages needing review: {meeting.unreadablePageNumbers.join(', ')}</small>}
              </section>}
              {meeting.rejectedItems > 0 && <div className="mai-alert mai-alert--warning"><strong>{meeting.rejectedItems} item(s) rejected by evidence validation.</strong><span>The AI service did not find the supplied quote in the source transcript, so those items were not added to review.</span></div>}
              {meeting.unresolvedReferences?.length > 0 && <div className="mai-alert mai-alert--warning"><strong>Unresolved references</strong><span>{meeting.unresolvedReferences.join(' · ')}</span></div>}
              {meeting.summary && <section className="mai-summary"><span>AI SUMMARY</span><p>{meeting.summary}</p></section>}
              {meeting.notes && <section className="mai-summary"><span>MEETING NOTES</span><p>{meeting.notes}</p></section>}
              {meeting.runInfo && <details className="mai-run-info"><summary>AI processing details</summary>
                {meeting.runInfo.models && <div><strong>Model routing</strong><TextList values={Object.entries(meeting.runInfo.models).map(([step, model]) => `${pretty(step)}: ${model || 'not reported'}`)}/></div>}
                {meeting.runInfo.seconds && <div><strong>Processing time</strong><TextList values={Object.entries(meeting.runInfo.seconds).map(([step, seconds]) => `${pretty(step)}: ${seconds}s`)}/></div>}
                {meeting.runInfo.prompts && <div><strong>Prompt versions</strong><TextList values={Object.entries(meeting.runInfo.prompts).map(([step, version]) => `${pretty(step)}: ${version}`)}/></div>}
                {meeting.runInfo.extractRoute && <small>Extraction route: {meeting.runInfo.extractRoute}</small>}
                {meeting.runInfo.extractFallback && <small>Extraction fallback: {meeting.runInfo.extractFallback}</small>}
              </details>}

              <div className="mai-item-heading"><div><h3>Evidence review</h3></div><span>{filteredItems.length} of {items.length} items</span></div>
              {items.length > 0 && <div className="mai-evidence-toolbar"><label>Filter evidence<select value={evidenceFilter} onChange={event => setEvidenceFilter(event.target.value)}><option value="all">All evidence</option><option value="pending">Needs review</option>{itemKinds.map(([kind,label]) => <option key={kind} value={kind}>{label} ({counts[kind] || 0})</option>)}</select></label><label>Search evidence<input value={evidenceQuery} onChange={event => setEvidenceQuery(event.target.value)} placeholder="Find text or quote…"/></label></div>}
              {items.length ? <div className="mai-items">{filteredItems.length === 0 && <p className="mai-empty-items">No evidence matches this filter.</p>}{filteredItems.map((item) => {
                const isProposal = Boolean(item.needsReview || String(item.text || '').startsWith('Proposed:'));
                return <article className={`mai-item ${isProposal ? 'mai-item--proposal' : ''}`} key={item.id}>
                  <div className="mai-item-top"><span className={`mai-kind mai-kind--${item.type}`}>{pretty(item.type)}</span><span className="mai-item-state">{pretty(item.status)}{isProposal ? ' · Proposal to review' : ''}</span></div>
                  <h4 dir="auto">{item.text}</h4>
                  {item.userStory && <p className="mai-user-story">{item.userStory}</p>}
                  {(item.evidence || item.evidenceLines?.length > 0 || item.evidencePages?.length > 0) && <blockquote>{item.evidence}{item.evidenceLines?.length > 0 && <small> · Lines {item.evidenceLines.join(', ')}</small>}{item.evidencePages?.length > 0 && <small> · Pages {item.evidencePages.join(', ')}</small>}</blockquote>}
                  {canViewOriginal && meeting.sourceType === 'pdf' && Number.isFinite(meeting.pageCount) && item.evidencePages?.length > 0 && <div className="mai-evidence-links">{[...new Set(item.evidencePages.map(Number))].filter(page => Number.isInteger(page) && page >= 1 && page <= meeting.pageCount).map(page => <MeetingPdfPageLink key={page} meeting={meeting} initial={page}>View page {page}</MeetingPdfPageLink>)}</div>}
                  <div className="mai-item-meta">
                    {item.speaker && <span>Speaker · {item.speaker}</span>}{item.owner && <span>Owner · {item.owner}</span>}{item.due && <span>Due · {item.due}</span>}
                    {item.priority && <span>Priority · {pretty(item.priority)}</span>}{item.category && <span>Scope · {pretty(item.category)}</span>}{item.clarity && <span>Clarity · {pretty(item.clarity)}</span>}
                    {item.relation && <span>Relation · {pretty(item.relation)}</span>}
                  </div>
                  {item.relationNote && <p className="mai-question">Context: {item.relationNote}</p>}
                  {item.relatedKeys?.length > 0 && <p className="mai-question">Related project tickets: {item.relatedKeys.join(' · ')}</p>}
                  {item.acceptanceSaid?.length > 0 && <div className="mai-criteria"><strong>Acceptance criteria mentioned in the meeting</strong><TextList values={item.acceptanceSaid}/></div>}
                  {item.acceptanceSuggested?.length > 0 && <div className="mai-criteria mai-criteria--suggested"><strong>AI-suggested criteria · not agreed by the client</strong><TextList values={item.acceptanceSuggested}/></div>}
                  {item.priorityQuote && <p className="mai-question">Priority evidence: “{item.priorityQuote}”</p>}
                  {item.clarifyingQuestion && <p className="mai-question">Clarification needed: {item.clarifyingQuestion}</p>}
                  {item.suggestedLinks?.length > 0 && meeting.status === "pending_review" && canApprove && <div className="mai-suggestions mai-suggestions--select"><strong>Suggested Jira links · select only links you have verified</strong><div>{item.suggestedLinks.map((link) => { const key = typeof link === 'string' ? link : (link.key || link.jiraKey); return key ? <label key={key}><input type="checkbox" checked={(jiraLinks[item.id] || []).includes(key)} onChange={(event) => setJiraLinks((current) => ({ ...current, [item.id]: event.target.checked ? [...new Set([...(current[item.id] || []), key])] : (current[item.id] || []).filter((value) => value !== key) }))}/>{key}</label> : null; })}</div></div>}
                  {item.jiraLinks?.length > 0 && <div className="mai-suggestions"><strong>Confirmed Jira links</strong><span>{item.jiraLinks.map((link) => link.key || link).join(' · ')}</span></div>}
                  {item.answeredBy?.length > 0 && <div className="mai-history-links"><strong>Answered by a later meeting</strong>{item.answeredBy.map((entry) => <div key={entry.id}><b>{entry.title || 'Meeting'} · {entry.meetingDate || ''}</b><p>{entry.text}</p></div>)}</div>}
                  {item.relatedEarlier?.length > 0 && <div className="mai-history-links"><strong>Related earlier meeting evidence</strong>{item.relatedEarlier.map((entry) => <div key={entry.id}><b>{entry.title || pretty(entry.type)} · {entry.meetingDate || ''}</b><p>{entry.text}</p></div>)}</div>}
                  {item.drafts?.length > 0 && <div className="mai-drafts"><strong>Jira drafts · separate approval required</strong>{item.drafts.map((draft) => <section key={draft.id}>
                    <div><b>{draft.title}</b><StatePill value={draft.status || 'pending'}/></div>
                    {draft.description && <p>{draft.description}</p>}
                    {draft.acceptance?.length > 0 && <div><small>Acceptance criteria</small><TextList values={draft.acceptance}/></div>}
                    {draft.subtasks?.length > 0 && <div><small>Suggested subtasks</small><TextList values={draft.subtasks.map((subtask) => typeof subtask === 'string' ? subtask : [subtask.title, subtask.tag, subtask.assignee || subtask.suggestedAssignee, subtask.storyPoints != null ? `${subtask.storyPoints} points` : '', subtask.estimateHours != null ? `${subtask.estimateHours} hours` : ''].filter(Boolean).join(' · '))}/></div>}
                    {draft.estimateBasedOn?.length > 0 && <div><small>Estimate based on similar Jira tickets</small><TextList values={draft.estimateBasedOn}/></div>}
                    <div className="mai-draft-meta">{draft.storyPoints != null && <small>{draft.storyPoints} story points</small>}{draft.estimateHours != null && <small>{draft.estimateHours} hours</small>}{draft.jiraLabel && <small>Link label: {draft.jiraLabel}</small>}{draft.stale && <small>Draft needs refresh after document edits</small>}</div>
                    {meeting.status === 'approved' && draft.status === 'pending' && <div className="mai-draft-review-controls">
                      {canEditDraft && <button type="button" className="mai-secondary" onClick={() => setEditingDraft(draft)}>Edit draft</button>}
                      {canApproveDraft && <button type="button" className="mai-primary" onClick={() => handleDraftReview(draft, 'approve')} disabled={busy === `draft:${draft.id}`}>{busy === `draft:${draft.id}` ? 'Approving…' : 'Approve draft'}</button>}
                    </div>}
                    {meeting.status === 'approved' && draft.status === 'pending' && <small className="mai-draft-wait">Draft approval is independent from evidence approval and Jira publication. Revision: {draft.revision}</small>}
                    {draft.jiraKey && <p className="mai-published">Published as {draft.jiraKey}</p>}
                    {!draft.jiraKey && meeting.status === 'approved' && draft.status === 'approved' && !draft.stale && !item.needsReview && canPublish && <button type="button" className="mai-secondary mai-publish" onClick={() => handlePublishDraft(draft)} disabled={busy === `publish:${draft.id}`}>Open Jira publication</button>}
                    {!draft.jiraKey && draft.stale && <small className="mai-draft-wait">This draft is stale after a document edit and cannot be published safely. Regenerate or review it in the backend before publishing.</small>}
                    {!draft.jiraKey && !draft.stale && (draft.status !== 'approved' || item.needsReview) && <small className="mai-draft-wait">Publish is unavailable until this item and draft are approved.</small>}
                  </section>)}</div>}
                  {meeting.status === 'pending_review' && canApprove && <div className="mai-review-controls">
                    <select aria-label={`Review ${item.text}`} value={decisions[item.id] || ''} onChange={(event) => setDecisions((current) => ({ ...current, [item.id]: event.target.value }))}>
                      <option value="">Choose item decision</option><option value="approve">Approve item</option><option value="delete">Delete item</option>
                    </select>
                    {item.suggestedLinks?.length > 0 && <small className="mai-review-hint">Select only verified Jira links above.</small>}
                  </div>}
                </article>;
              })}</div> : meeting.status !== 'processing' && <div className="mai-empty-items">No extracted items were returned for this meeting. Review the source details and analysis note before approving.</div>}
              {meeting.scope && <div className="mai-scope-grid">{[['Agreed', meeting.scope.agreed], ['Out of scope', meeting.scope.outOfScope], ['Open', meeting.scope.open]].map(([label, values]) => <div key={label}><strong>{label}</strong><TextList values={(values || []).map((id) => items.find((item) => item.id === id)?.text || id)} empty="None detected."/></div>)}</div>}
              {meeting.status === 'pending_review' && canEdit && <section className="mai-document">
                <div className="mai-item-heading"><div><span className="mai-step">REVIEW DOCUMENT</span><h3>Meeting document</h3></div><span>{documentDirty ? 'Unsaved changes' : 'Saved'}</span></div>
                <textarea rows={9} maxLength={40000} value={documentText} onChange={(event) => { setDocumentText(event.target.value); setDocumentDirty(true); }}/>
                {canRewrite && <div className="mai-rewrite-block"><label>What should the AI change?<input value={rewritePrompt} onChange={(event) => setRewritePrompt(event.target.value)} maxLength={500} placeholder="Ask AI to clarify, reorganize or rewrite…"/></label><label>Section or passage to target <small className="mai-inline-hint">Optional · leave blank to rewrite the whole document</small><textarea rows={2} maxLength={8000} value={rewritePart} onChange={(event) => setRewritePart(event.target.value)} placeholder="Paste a heading or exact passage to focus the rewrite…"/></label><button type="button" onClick={handleRewrite} disabled={busy === 'rewrite' || !rewritePrompt.trim()}>{busy === 'rewrite' ? 'Rewriting…' : 'Suggest rewrite'}</button></div>}
                {rewriteWarnings.length > 0 && <div className="mai-alert mai-alert--warning"><strong>Check these AI-generated details</strong><TextList values={rewriteWarnings} empty="No warnings."/></div>}
                <div className="mai-doc-actions"><button type="button" className="mai-secondary" onClick={handleSaveDocument} disabled={busy === 'save' || !documentDirty}>{busy === 'save' ? 'Saving…' : 'Save document and synchronize items'}</button></div>
              </section>}
              <footer className="mai-analysis-footer">
                <button type="button" className="mai-secondary" onClick={resetMeeting}>Start another meeting</button>
                {meeting.status === 'pending_review' && canApprove && <button type="button" className="mai-primary" onClick={handleReview} disabled={busy === 'review'}>{busy === 'review' ? 'Saving review…' : items.length ? 'Save evidence review decisions' : 'Approve empty analysis'} <b>→</b></button>}
                {meeting.status === 'approved' && canExport && <button type="button" className="mai-primary" onClick={handlePdf} disabled={busy === 'pdf'}>{busy === 'pdf' ? 'Preparing PDF…' : 'Export approved requirements PDF'} <b>↓</b></button>}
              </footer>
            </>}
          </section>

          <aside className="mai-side-card">
            {!meeting && <div className="mai-brand-hero" aria-hidden="true"><img src={`${import.meta.env.BASE_URL}assets/syntrace-mark.webp`} alt="" /></div>}
            <div className="mai-side-head"><WorkspaceIcon name={meeting ? "tasks" : "spark"} size={22}/><div><strong>{meeting ? 'Review progress' : 'Analysis workflow'}</strong><small>{currentProject?.name || 'Select a project'}</small></div></div>
            {meeting && <div className="mai-review-progress"><StatePill value={meeting.status}/><strong>{items.filter(item => item.status === 'approved').length} / {items.length} approved</strong><progress max={Math.max(items.length,1)} value={items.filter(item => item.status === 'approved').length}/><small>{Object.values(decisions).filter(Boolean).length} unsaved decisions</small></div>}
            <div className="mai-capability-list">
              {[
                ['tasks', 'Evidence review', 'Review each extracted item before approval.', canApprove],
                ['database', 'Project memory', 'Approved requirements and open questions.', canReadApproved],
                ['chat', 'Transcript assistant', 'Manual transcript questions and risks.', canManageLive],
                ['link', 'Jira publication', 'Publish approved, current drafts only.', canPublish],
              ].map(([icon, label, detail, available]) => <div key={icon}><span><WorkspaceIcon name={icon} size={20}/></span><section><strong>{label}</strong><small>{detail}</small><em className={available ? '' : 'is-pending'}>{loadingPermissions ? 'Checking…' : available ? 'Available' : 'Restricted'}</em></section></div>)}
            </div>
            <div className="mai-side-note"><strong>Review before publishing</strong><p>AI suggestions are not client agreements. Evidence approval updates project memory; Jira drafts require separate approval.</p></div>
            <div className="mai-quick-links"><button type="button" onClick={() => setView('meetings')}><WorkspaceIcon name="calendar"/> Meeting history <WorkspaceIcon name="arrow" size={14}/></button><button type="button" onClick={() => setView('memory')}><WorkspaceIcon name="database"/> Project memory <WorkspaceIcon name="arrow" size={14}/></button></div>
          </aside>
        </div>
      </>}

      {view === 'meetings' && <section className="mai-main-card mai-secondary-view">
        <div className="mai-card-heading"><div><h2>Meetings in this project</h2><p>Browse processing state, review progress, and approved meetings. The list does not return transcripts.</p></div><button type="button" className="mai-secondary" onClick={refreshMeetingList} disabled={loadingMeetings}>{loadingMeetings ? 'Refreshing…' : 'Refresh list'}</button></div>
        <div className="mai-list-toolbar"><label>Status<select value={meetingStatus} onChange={(event) => setMeetingStatus(event.target.value)}>{statusOptions.filter(([value]) => value !== 'processing' || canReadPending).filter(([value]) => value !== 'pending_review' || canReadPending).filter(([value]) => value !== 'failed' || canReadPending).map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label><span>{meetingRows.length} meetings</span></div>
        {!canReadApproved && !canReadPending ? <div className="mai-empty-items">Your role does not have Meetings.ReadApproved or Meetings.ReadPending.</div> : loadingMeetings ? <div className="mai-processing"><span className="mai-spinner"/><strong>Loading project meetings…</strong></div> : meetingRows.length ? <div className="mai-meeting-list">{meetingRows.map((row) => <article key={row.sourceId}>
          <div className="mai-meeting-row-main"><div><strong>{row.title || `${pretty(row.sourceType)} meeting`}</strong><small>{row.meetingDate || 'Date not supplied'} · {row.sourceType}</small></div><StatePill value={row.status}/></div>
          <div className="mai-meeting-row-meta"><span>{row.items ?? 0} extracted items</span><span>{row.toReview ?? 0} require review</span>{row.linkedSourceId && <span>Correction of {row.linkedSourceId}</span>}</div>
          {row.error && <p className="mai-question">{row.error}</p>}
          <div className="mai-meeting-row-actions"><button type="button" className="mai-secondary" onClick={() => openMeeting(row.sourceId)} disabled={busy === `open:${row.sourceId}`}>{busy === `open:${row.sourceId}` ? 'Opening…' : 'Open details'}</button>
            {row.status === 'failed' && canCreate && <button type="button" className="mai-secondary" onClick={() => handleRetry(row.sourceId)} disabled={busy === `retry:${row.sourceId}`}>Retry</button>}
            {row.status === 'approved' && canCreate && canReadApproved && <button type="button" className="mai-secondary" onClick={() => goToCorrection(row)}>Add correction</button>}
            {canDelete && (row.status === 'approved' ? canReadApproved : canReadPending) && <button type="button" className="mai-danger" onClick={() => handleDelete(row.sourceId)} disabled={busy === `delete:${row.sourceId}`}>Delete</button>}
          </div>
        </article>)}</div> : <div className="mai-empty-items">No meetings found for this project and status.</div>}
      </section>}

      {view === 'memory' && <section className="mai-main-card mai-secondary-view">
        <div className="mai-card-heading"><div><h2>Project memory</h2><p>Requirement lifecycle across approved meetings, including clarifications, edits, drops and restorations.</p></div><button type="button" className="mai-secondary" onClick={refreshProjectMemory} disabled={loadingMemory || !canReadApproved}>{loadingMemory ? 'Refreshing…' : 'Refresh memory'}</button></div>
        {!canReadApproved ? <div className="mai-empty-items">This section requires Meetings.ReadApproved.</div> : <>
          <section className="mai-memory-section"><div className="mai-item-heading"><div><span className="mai-step">REQUIREMENTS</span><h3>Requirement history</h3></div><span>{historyRows.length} records</span></div>
            <div className="mai-memory-search"><input value={historyQuery} onChange={(event) => setHistoryQuery(event.target.value)} onKeyDown={(event) => { if (event.key === 'Enter') refreshProjectMemory(); }} placeholder="Search requirement text or lifecycle history…"/><button type="button" className="mai-secondary" onClick={refreshProjectMemory} disabled={loadingMemory}>Search</button></div>
            {historyRows.length ? <div className="mai-requirement-list">{historyRows.map((requirement) => <article key={requirement.id}>
              <div className="mai-meeting-row-main"><StatePill value={requirement.status}/><small>Updated {requirement.updatedAt || 'date unavailable'}</small></div>
              <textarea rows={2} maxLength={400} value={editingRequirement[requirement.id] ?? requirement.text} onChange={(event) => setEditingRequirement((current) => ({ ...current, [requirement.id]: event.target.value }))} disabled={!canEditRequirement}/>
              {canEditRequirement && <div className="mai-meeting-row-actions"><button type="button" className="mai-secondary" onClick={() => handleSaveRequirement(requirement.id)} disabled={busy === `requirement:${requirement.id}` || (editingRequirement[requirement.id] ?? requirement.text) === requirement.text}>{busy === `requirement:${requirement.id}` ? 'Saving…' : 'Save requirement edit'}</button></div>}
              {requirement.changes?.length > 0 && <div className="mai-change-list"><strong>Lifecycle</strong>{requirement.changes.map((change, index) => <div key={`${change.at || index}-${index}`}><span>{pretty(change.type)} · {change.meeting || (change.by ? `Edited by ${change.by}` : 'Project history')}</span><small>{change.meetingDate || change.at || ''}</small>{change.before && <p>Before: {change.before}</p>}{change.after && <p>After: {change.after}</p>}{change.quote && <blockquote>{change.quote}{change.lines?.length ? ` · Lines ${change.lines.join(', ')}` : ''}</blockquote>}{change.note && <small>{change.note}</small>}</div>)}</div>}
            </article>)}</div> : <div className="mai-empty-items">No approved requirement history was found for this project.</div>}
          </section>
          <section className="mai-memory-section"><div className="mai-item-heading"><div><span className="mai-step">OPEN QUESTIONS</span><h3>Questions still awaiting an answer</h3></div><span>{openQuestions.length}</span></div>
            {openQuestions.length ? <div className="mai-open-question-list">{openQuestions.map((question) => <article key={question.id}><strong>{question.text}</strong>{question.quote && <blockquote>{question.quote}</blockquote>}<small>{question.meeting || 'Earlier meeting'} · {question.meetingDate || 'Date not supplied'}</small></article>)}</div> : <div className="mai-empty-items">No unanswered questions from approved meetings.</div>}
          </section>
        </>}
      </section>}

      {view === 'live' && <section className="mai-main-card mai-secondary-view">
        <div className="mai-card-heading"><div><h2>Transcript assistant</h2><p>Paste a transcript as it grows (manual input, not a video call). The AI reads new lines, checks project context and suggests questions, missing details, conflicts and risks.</p></div>{liveSession && <StatePill value={liveSession.status || "live"}/>}</div>
        {!canManageLive ? <div className="mai-empty-items">This section requires Meetings.ManageLiveSessions. Starting or continuing a session is checked by the backend.</div> : !liveSession ? <form className="mai-form mai-live-start" onSubmit={handleStartLive}>
          <div className="mai-form-grid"><label className="mai-full">Meeting title<input value={liveTitle} onChange={(event) => setLiveTitle(event.target.value)} maxLength={300} placeholder="Optional meeting title"/></label></div>
          <button type="submit" className="mai-primary" disabled={busy === 'live-start' || !projectKey}>{busy === 'live-start' ? 'Starting…' : 'Start live assistant'} <b>→</b></button>
        </form> : <>
          <div className="mai-live-session-head"><div><strong>{liveSession.title || 'Live meeting session'}</strong><small>{liveSession.projectKey || currentProject?.name || projectKey} · {liveSession.sessionId}</small></div><StatePill value={liveSession.status || 'live'}/></div>
          <label className="mai-live-transcript">Transcript so far<textarea rows={12} maxLength={400000} value={liveTranscript} onChange={(event) => setLiveTranscript(event.target.value)} placeholder="Paste the transcript from the beginning. On each request, only new lines are analyzed…"/></label>
          <div className="mai-live-question"><input value={liveQuestion} onChange={(event) => setLiveQuestion(event.target.value)} maxLength={400} placeholder="Ask about what the client said or earlier project requirements…"/><button type="button" className="mai-primary" onClick={handleLiveAssist} disabled={busy === 'live-assist'}>{busy === 'live-assist' ? 'Checking…' : 'Get live help'}</button></div>
          {liveAnswer?.text && <div className="mai-live-answer"><strong>Answer from the meeting and project context</strong><p>{liveAnswer.text}</p>{liveAnswer.quote && <blockquote>{liveAnswer.quote}{liveAnswer.lines?.length ? ` · Lines ${liveAnswer.lines.join(', ')}` : ''}</blockquote>}</div>}
          <div className="mai-live-actions"><button type="button" className="mai-secondary" onClick={handleWrapUp} disabled={busy === 'live-wrap' || !liveTranscript.trim()}>{busy === 'live-wrap' ? 'Checking wrap-up…' : 'Check before ending'}</button><button type="button" className="mai-secondary" onClick={() => handleEndLive(false)} disabled={busy === 'live-end'}>End without submitting transcript</button>{canCreate && <button type="button" className="mai-primary" onClick={() => handleEndLive(true)} disabled={busy === 'live-end' || !liveTranscript.trim()}>{busy === 'live-end' ? 'Ending…' : 'End and send for review'}</button>}<button type="button" className="mai-danger" onClick={handleDeleteLive} disabled={busy === 'live-delete'}>Delete session</button></div>
          <div className="mai-item-heading"><div><span className="mai-step">NEW SIGNALS</span><h3>Suggestions and risks</h3></div><span>{liveSuggestions.length}</span></div>
          {liveSuggestions.length ? <div className="mai-live-suggestions">{liveSuggestions.map((suggestion) => <article key={suggestion.id}><div><StatePill value={suggestion.kind}/><button type="button" className="mai-text-button" onClick={() => dismissLiveSuggestion(suggestion.id)}>Mark asked / not needed</button></div><strong>{suggestion.text}</strong>{suggestion.quote && <blockquote>{suggestion.quote}{suggestion.lines?.length ? ` · Lines ${suggestion.lines.join(', ')}` : ''}</blockquote>}{suggestion.ref && <small>Related project context: {suggestion.ref.where || suggestion.ref.text}</small>}</article>)}</div> : <div className="mai-empty-items">No suggestions yet. Paste the transcript and select Get live help.</div>}
          {wrapSuggestions.length > 0 && <section className="mai-wrap-up"><strong>Wrap-up / next meeting</strong><div className="mai-live-suggestions">{wrapSuggestions.map((suggestion) => <article key={suggestion.id}><StatePill value={suggestion.kind}/><p>{suggestion.text}</p>{suggestion.quote && <blockquote>{suggestion.quote}</blockquote>}</article>)}</div></section>}
          <p className="mai-live-safety">Live suggestions are advisory. They do not write to project memory or Jira. Ending with transcript submits a new online meeting for the standard evidence review.</p>
        </>}
        {!liveSession && nextMeetingPrompts.length > 0 && <section className="mai-wrap-up"><strong>Carry forward to the next meeting</strong><div className="mai-live-suggestions">{nextMeetingPrompts.map((prompt) => <article key={prompt.id}><StatePill value={prompt.kind}/><p>{prompt.text}</p>{prompt.quote && <blockquote>{prompt.quote}</blockquote>}</article>)}</div></section>}
      </section>}
      {editingDraft && <DraftEditor
        draft={editingDraft}
        busy={busy === `draft:${editingDraft.id}`}
        canEdit={canEditDraft}
        canApprove={canApproveDraft}
        onClose={() => setEditingDraft(null)}
        onSave={(fields) => handleDraftReview(editingDraft, 'save', fields)}
        onApprove={(fields) => handleDraftReview(editingDraft, 'approve', fields)}
      />}
    </main>
  );
}
