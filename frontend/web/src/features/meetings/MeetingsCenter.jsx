import { checkedConsent, checkedJoin } from './meetingIdentity.js';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  cancelMeetingRoom, createMeetingInvitation, createMeetingRoom, endMeetingRoom,
  getMeetingCapabilities, getMeetingCopilot, getMeetingFinalization, getMeetingRoom, getMeetingTranscript, joinMeetingRoom, leaveMeetingRoom, listMeetingInvitations, listMeetingParticipants,
  listMeetingRooms, removeMeetingParticipant, startMeetingRoom,
  revokeMeetingInvitation, wrapUpMeetingCopilot, updateOwnMeetingConsent, rejoinMeetingRoom, getRecoveredCopilotAnswer, normalizeCopilotAnswer, askMeetingCopilot, dismissMeetingSuggestion,
} from './meetingRoomService.js';
import { buildPublicGuestJoinUrl } from './guestLink.js';
import { useProjectStatusEvent } from '../../realtime/RealtimeProvider.jsx';
import { PROJECT_HUB_EVENTS } from '../../realtime/hubContract.js';
import { unwatchMeeting, watchMeeting } from '../../realtime/projectStatusRealtimeClient.js';
import MeetingAI from '../../components/Workspace/MeetingAI.jsx';
import MeetingRoomPanel from './MeetingRoomPanel.jsx';
import './live-meetings.css';
import './meeting-reference.css';
import jarvisArt from '../../components/Jarvis/assets/jarvis-approved.webp';

const read = (item, camel, pascal) => item?.[camel] ?? item?.[pascal];
const projectId = (item) => String(read(item, 'projectId', 'ProjectId') ?? read(item, 'id', 'Id') ?? '');
const projectName = (item) => String(read(item, 'projectName', 'ProjectName') ?? read(item, 'name', 'Name') ?? projectId(item));
const errorText = (error) => error?.data?.detail || error?.data?.message || error?.message || 'The meeting request could not be completed.';
const statusTone = (status) => /live|started|active/i.test(status || '') ? 'live' : /ended|cancel/i.test(status || '') ? 'muted' : 'pending';
const secureId = () => {
  if (globalThis.crypto?.randomUUID) return globalThis.crypto.randomUUID();
  throw new Error('Secure request IDs are unavailable in this browser.');
};

export default function MeetingsCenter({ projects = [] }) {
  const availableProjects = useMemo(() => projects.filter((item) => projectId(item)), [projects]);
  const [selectedProject, setSelectedProject] = useState(() => projectId(availableProjects[0]));
  const [rooms, setRooms] = useState([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const [title, setTitle] = useState('');
  const [creating, setCreating] = useState(false);
  const [busyId, setBusyId] = useState('');
  const [activeRoom, setActiveRoom] = useState(null);
  const [joinDetails, setJoinDetails] = useState(null);
  const [consent, setConsent] = useState('');
  const [capabilities, setCapabilities] = useState(null);
  const [participants, setParticipants] = useState([]);
  const [invitations, setInvitations] = useState([]);
  const [inviteExpiry, setInviteExpiry] = useState('60');
  const [inviteUses, setInviteUses] = useState('10');
  const [inviteBusy, setInviteBusy] = useState(false);
  const [inviteUrl, setInviteUrl] = useState('');
  const [roomError, setRoomError] = useState('');
  const [transcript, setTranscript] = useState([]);
  const [copilot, setCopilot] = useState(null);
  const [finalization, setFinalization] = useState(null);
  const [copilotQuestion, setCopilotQuestion] = useState('');
  const [copilotBusy, setCopilotBusy] = useState(false);
  const [copilotAnswer, setCopilotAnswer] = useState('');
  const [copilotStatus, setCopilotStatus] = useState('');
  const [mediaVersion, setMediaVersion] = useState(0);
  const evidenceScope = useRef('');
  const recoveredOperation = useRef('');
  const applyCopilot = useCallback((value) => { if (value.evidenceScopeId !== evidenceScope.current) { evidenceScope.current = value.evidenceScopeId; setCopilotAnswer(''); recoveredOperation.current = ''; } setCopilot(value); }, []);
  const roomSequence = useRef(0);
  const refreshSequence = useRef(0);
  const [reviewSource, setReviewSource] = useState('');
  const [checkingReview, setCheckingReview] = useState(false);
  const privateEpoch = useRef(0);
  const inviteEpoch = useRef(0);
  const clearCopilot = useCallback(() => {
    privateEpoch.current += 1;
    evidenceScope.current = ''; recoveredOperation.current = '';
    setCopilot(null); setCopilotAnswer(''); setCopilotQuestion(''); setCopilotStatus('');
  }, []);
  const readRoom = useCallback(async (id) => {
    const sequence = roomSequence.current;
    const update = ++refreshSequence.current;
    const epoch = privateEpoch.current;
    const [room, access, finalState] = await Promise.allSettled([
      getMeetingRoom(id), getMeetingCapabilities(id), getMeetingFinalization(id),
    ]);
    const current = () => sequence === roomSequence.current && update === refreshSequence.current;
    if (!current()) return;
    if (room.status === 'fulfilled' && room.value.id === id) {
      setActiveRoom(room.value);
      if (/ended|cancelled|canceled/i.test(room.value.status)) setJoinDetails(null);
    }
    const rights = access.status === 'fulfilled' && room.value?.id === id ? access.value : null;
    if (access.status === 'rejected') setRoomError(errorText(access.reason));
    if (epoch !== privateEpoch.current) return;
    setCapabilities(rights);
    if (!rights?.isHost) { setParticipants([]); setReviewSource(''); }
    if (!rights?.canManageInvitations) { inviteEpoch.current += 1; setInvitations([]); setInviteUrl(''); }
    setFinalization(rights?.isHost && finalState.status === 'fulfilled' && finalState.value.meetingId === id ? finalState.value : null);
    if (!rights?.canReadTranscript) setTranscript([]);
    if (!rights?.canUseCopilot) clearCopilot();
    const [people, lines, assistant] = await Promise.allSettled([
      rights?.isHost ? listMeetingParticipants(id) : null,
      rights?.canReadTranscript ? getMeetingTranscript(id) : null,
      rights?.canUseCopilot ? getMeetingCopilot(id) : null,
    ]);
    if (!current()) return;
    setParticipants(people.value?.items || []);
    setTranscript(lines.value?.items || []);
    if (epoch === privateEpoch.current) {
      if (assistant.value) applyCopilot(assistant.value);
      else clearCopilot();
    }
    return rights;
  }, [applyCopilot, clearCopilot]);
  const [consentBusy, setConsentBusy] = useState(false);
  useEffect(() => () => { roomSequence.current += 1; }, []);

  useEffect(() => { if (!selectedProject && availableProjects[0]) setSelectedProject(projectId(availableProjects[0])); }, [availableProjects, selectedProject]);

  const refresh = useCallback(async () => {
    if (!selectedProject) { setRooms([]); return; }
    setLoading(true); setError('');
    try { const result = await listMeetingRooms(selectedProject, 1, 50); setRooms(result.items); }
    catch (err) { setError(errorText(err)); }
    finally { setLoading(false); }
  }, [selectedProject]);
  useEffect(() => { refresh(); }, [refresh]);

  const handleMeetingChanged = useCallback((payload) => {
    const id = String(read(payload, 'meetingId', 'MeetingId') ?? read(payload, 'id', 'Id') ?? '');
    if (!id || activeRoom?.id !== id) return;
    void readRoom(id);
  }, [activeRoom?.id, readRoom]);
  useProjectStatusEvent(PROJECT_HUB_EVENTS.meetingRoomChanged, handleMeetingChanged);
  useEffect(() => {
    if (!activeRoom?.id) return undefined;
    const id = activeRoom.id, sequence = roomSequence.current;
    watchMeeting(id);
    const revalidate = () => { if (roomSequence.current === sequence) void readRoom(id); };
    const timer = window.setInterval(revalidate, 20000);
    window.addEventListener('focus', revalidate);
    window.addEventListener('online', revalidate);
    return () => {
      window.clearInterval(timer);
      window.removeEventListener('focus', revalidate);
      window.removeEventListener('online', revalidate);
      unwatchMeeting(id);
    };
  }, [activeRoom?.id, readRoom]);

  const openRoom = async (room) => {
    const sequence = ++roomSequence.current;
    setBusyId(''); setCopilotBusy(false); setInviteBusy(false); setConsentBusy(false);
    setReviewSource(''); setCheckingReview(false); setActiveRoom(room); setJoinDetails(null); setRoomError(''); setConsent(''); setCapabilities(null); setParticipants([]); setInvitations([]); setInviteUrl(''); setCopilotQuestion('');
    setTranscript([]); setCopilot(null); setCopilotAnswer(''); setCopilotStatus(''); evidenceScope.current = ''; recoveredOperation.current = ''; setFinalization(null);
    const rights = await readRoom(room.id);
    if (sequence !== roomSequence.current || !rights?.canManageInvitations) return;
    const version = refreshSequence.current;
    try {
      const invites = await listMeetingInvitations(room.id);
      if (sequence === roomSequence.current && version === refreshSequence.current) setInvitations(invites.items);
    } catch (err) {
      if (sequence === roomSequence.current && version === refreshSequence.current) setRoomError(errorText(err));
    }
  };
  const closeRoom = async () => { if (activeRoom?.id) { try { if (joinDetails) await leaveMeetingRoom(activeRoom.id); } catch (err) { setRoomError(errorText(err)); return; } } roomSequence.current += 1; setActiveRoom(null); setJoinDetails(null); setCapabilities(null); setParticipants([]); setInvitations([]); setRoomError(''); setInviteUrl(''); refresh(); };

  const createRoom = async (event) => {
    event.preventDefault();
    if (!selectedProject || !title.trim() || creating) return;
    const sequence = roomSequence.current;
    setCreating(true); setError('');
    try {
      const requestId = secureId();
      const room = await createMeetingRoom(selectedProject, title.trim(), requestId);
      setTitle(''); await refresh(); if (sequence === roomSequence.current) await openRoom(room);
    } catch (err) { setError(errorText(err)); }
    finally { setCreating(false); }
  };
  const runRoomAction = async (id, action) => {
    const sequence = roomSequence.current;
    setBusyId(id); setError('');
    try {
      if (action === 'start') await startMeetingRoom(id);
      if (action === 'cancel') await cancelMeetingRoom(id);
      if (action === 'end') await endMeetingRoom(id);
      await refresh();
      if (sequence === roomSequence.current && activeRoom?.id === id) await readRoom(id);
    } catch (err) {
      if (sequence === roomSequence.current && activeRoom?.id === id) setRoomError(errorText(err));
      else setError(errorText(err));
    }
    finally { if (sequence === roomSequence.current) setBusyId(''); }
  };
  const join = async () => {
    if (!activeRoom || consent === '') { setRoomError('Choose whether you consent to meeting transcription before joining.'); return; }
    setBusyId(activeRoom.id); setRoomError('');
    const sequence = roomSequence.current, id = activeRoom.id;
    try {
      const joined = await joinMeetingRoom(id, consent === 'yes');
      if (sequence === roomSequence.current) setJoinDetails(checkedJoin(id, joined));
    } catch (err) { if (sequence === roomSequence.current) setRoomError(errorText(err)); }
    finally { if (sequence === roomSequence.current) setBusyId(''); }
  };
  const leaveEmployeeMeeting = async () => {
    if (!activeRoom) return;
    const sequence = roomSequence.current;
    try { await leaveMeetingRoom(activeRoom.id); if (sequence === roomSequence.current) setJoinDetails(null); }
    catch (err) { if (sequence === roomSequence.current) setRoomError(errorText(err)); }
  };
  const renewMedia = async () => {
    if (!activeRoom || !joinDetails) return;
    const id = activeRoom.id, sequence = roomSequence.current;
    const next = await rejoinMeetingRoom(id);
    if (sequence === roomSequence.current) { setJoinDetails(checkedJoin(id, next)); setMediaVersion(v => v+1); }
  };
  const changeConsent = async () => {
    if (!activeRoom || !joinDetails || consentBusy || consent === '') return;
    const sequence = roomSequence.current;
    setConsentBusy(true); setRoomError('');
    try {
      const receipt = await updateOwnMeetingConsent(activeRoom.id, consent === 'yes');
      checkedConsent(receipt, joinDetails.participantId, consent === 'yes');
      if (sequence === roomSequence.current) setJoinDetails(current => current ? { ...current, transcriptionConsent: consent === 'yes' } : current);
    } catch (err) { if (sequence === roomSequence.current) setRoomError(errorText(err)); }
    finally { if (sequence === roomSequence.current) setConsentBusy(false); }
  };
  useEffect(() => {
    const id = activeRoom?.id, operation = copilot?.recoveredAnswerOperationId;
    if (!id || !capabilities?.canUseCopilot || !operation || recoveredOperation.current === operation) return;
    let alive = true; const sequence = roomSequence.current, scope = evidenceScope.current;
    getRecoveredCopilotAnswer(id, operation).then(result => { if (alive && sequence === roomSequence.current && scope === evidenceScope.current) { const answer = normalizeCopilotAnswer(result); if (answer) { setCopilotAnswer(answer); recoveredOperation.current = operation; setCopilotStatus('Recovered answer received.'); } } }).catch(() => {});
    return () => { alive = false; };
  }, [activeRoom?.id, capabilities?.canUseCopilot, copilot?.recoveredAnswerOperationId]);
  const runCopilot = async (action, question = '') => {
    if (!activeRoom || copilotBusy || copilot?.isBusy || !capabilities?.canUseCopilot) return;
    const id = activeRoom.id, sequence = roomSequence.current;
    const epoch = privateEpoch.current, scope = evidenceScope.current;
    const valid = () => sequence === roomSequence.current && epoch === privateEpoch.current;
    setCopilotBusy(true); setRoomError(''); if (question) setCopilotStatus('Sending question…');
    try {
      const access = await getMeetingCapabilities(id);
      if (!valid() || scope !== evidenceScope.current) return;
      if (!access.canUseCopilot) setCapabilities(access);
      if (!access.canUseCopilot) { clearCopilot(); return; }
      const result = await action(id);
      if (!valid() || scope !== evidenceScope.current) return;
      if (result.evidenceScopeId !== evidenceScope.current) { evidenceScope.current = result.evidenceScopeId; setCopilotAnswer(''); recoveredOperation.current = ''; }
      setCopilot(current => ({ ...current, suggestions: result.suggestions, evidenceScopeId: result.evidenceScopeId }));
      if (result.answer) setCopilotAnswer(result.answer);
      if (question) { setCopilotQuestion(''); setCopilotStatus(result.answer ? 'Answer received.' : 'No immediate answer. Waiting for the meeting service.'); }
      const updated = await getMeetingCopilot(id);
      if (valid() && updated.evidenceScopeId === evidenceScope.current) applyCopilot(updated);
    } catch (err) { if (sequence === roomSequence.current) { setRoomError(errorText(err)); if (question) setCopilotStatus('Request could not be confirmed. No automatic resend.'); if (err?.status === 403) { clearCopilot(); setCapabilities(null); } } }
    finally { if (sequence === roomSequence.current) setCopilotBusy(false); }
  };
  const askCopilot = event => { event.preventDefault(); const question = copilotQuestion.trim(); if (question) runCopilot(id => askMeetingCopilot(id, question), question); };
  const dismissSuggestion = suggestionId => runCopilot(id => dismissMeetingSuggestion(id, suggestionId));
  const wrapUpCopilot = () => runCopilot(wrapUpMeetingCopilot);
  const createInvite = async () => {
    if (!activeRoom) return;
    const sequence = roomSequence.current, version = inviteEpoch.current;
    setInviteBusy(true); setRoomError('');
    try {
      const invite = await createMeetingInvitation(activeRoom.id, { expiresInMinutes: Number(inviteExpiry), maxUses: Number(inviteUses) });
      if (sequence !== roomSequence.current || version !== inviteEpoch.current) return;
      if (!invite.invitationToken) throw new Error('The backend did not return an invitation token.');
      const url = buildPublicGuestJoinUrl(invite.invitationToken);
      setInviteUrl(url);
      setInvitations((current) => [invite, ...current]);
    } catch (err) { if (sequence === roomSequence.current) setRoomError(errorText(err)); }
    finally { if (sequence === roomSequence.current) setInviteBusy(false); }
  };
  const revokeInvite = async (invite) => {
    const sequence = roomSequence.current;
    setRoomError('');
    try { await revokeMeetingInvitation(activeRoom.id, invite.id); if (sequence === roomSequence.current) setInvitations((current) => current.filter((item) => item.id !== invite.id)); }
    catch (err) { if (sequence === roomSequence.current) setRoomError(errorText(err)); }
  };
  const removeParticipant = async (participant) => {
    const sequence = roomSequence.current;
    try { await removeMeetingParticipant(activeRoom.id, participant.id); if (sequence === roomSequence.current) setParticipants((current) => current.filter((item) => item.id !== participant.id)); }
    catch (err) { if (sequence === roomSequence.current) setRoomError(errorText(err)); }
  };

  const ended = activeRoom?.status?.toLowerCase() === 'ended';
  const live = activeRoom?.status?.toLowerCase() === 'active';
  const created = activeRoom?.status?.toLowerCase() === 'created';
  const canReview = (value) => ended && capabilities?.isHost && value?.meetingId === activeRoom.id &&
    value.meetingStatus?.toLowerCase() === 'ended' && value.processingStatus?.toLowerCase() === 'completed' &&
    !value.isBusy && !value.error && Boolean(value.analysisSourceId);

  const checkReview = async () => {
    const sequence = roomSequence.current;
    const id = activeRoom.id;
    setCheckingReview(true); setRoomError('');
    try {
      const result = await getMeetingFinalization(id);
      if (sequence !== roomSequence.current || result.meetingId !== id) return;
      setFinalization(result);
      if (canReview(result)) setReviewSource(result.analysisSourceId);
    } catch (err) {
      if (sequence === roomSequence.current) { setFinalization(null); setRoomError(errorText(err)); }
    } finally {
      if (sequence === roomSequence.current) setCheckingReview(false);
    }
  };
  if (reviewSource && canReview(finalization) && finalization.analysisSourceId === reviewSource) {
    const matching = availableProjects.filter((project) => projectId(project) === activeRoom.projectId);
    if (matching.length === 1) return <MeetingAI key={reviewSource} projects={matching}
      initialSourceId={reviewSource} onBack={() => setReviewSource('')}/>;
  }

  if (activeRoom) return <section className="lm-page lm-reference lm-reference--room">
    <button className="lm-back" onClick={closeRoom} type="button">← Back to meetings</button>
    <div className="lm-heading"><div><span className="lm-eyebrow">LIVE SESSION</span><h1>{activeRoom.title || 'Meeting room'}</h1><p>Manage access, participants and the live session lifecycle.</p></div><span className={`lm-status lm-status--${statusTone(activeRoom.status)}`}>{activeRoom.status || 'Created'}</span></div>
    {roomError && <div className="lm-alert" role="alert">{roomError}</div>}
    {ended && capabilities?.isHost && <article className="lm-card lm-card--wide">
      <h2>Meeting review</h2>
      <p role="status">{finalization?.processingStatus || 'Waiting for the meeting summary'}</p>
      {finalization?.captureIncomplete && <p role="alert">Part of the recording is missing. Check the transcript before approval.</p>}
      {finalization?.error && <p role="alert">{finalization.error}</p>}
      <button className="lm-primary" type="button" disabled={checkingReview} onClick={checkReview}>
        {checkingReview ? 'Checking…' : canReview(finalization) ? 'Open meeting review' : 'Check analysis status'}
      </button>
    </article>}
    {joinDetails && <MeetingRoomPanel key={`${joinDetails.meetingId}:${mediaVersion}`} joinDetails={joinDetails} onLeave={leaveEmployeeMeeting} onRenew={renewMedia} onError={setRoomError}/>}
    <div className="lm-grid lm-reference-grid">
      <article className="lm-card lm-card--wide lm-card--controls"><div className="lm-card-head"><div><h2>{joinDetails ? 'Meeting controls' : 'Join this meeting'}</h2><p>Transcription consent is required as an explicit choice.</p></div><span className="lm-icon">◉</span></div>
        <div className="lm-consent"><label><input type="radio" name="meeting-consent" value="yes" checked={consent === 'yes'} onChange={() => setConsent('yes')}/> I consent to transcription</label><label><input type="radio" name="meeting-consent" value="no" checked={consent === 'no'} onChange={() => setConsent('no')}/> I do not consent to transcription</label></div>
        <button className="lm-primary" type="button" disabled={joinDetails ? consentBusy || consent === '' : !capabilities?.canJoin || consent === '' || !!busyId} onClick={joinDetails ? changeConsent : join}>{joinDetails ? (consentBusy ? 'Saving…' : 'Update consent') : busyId ? 'Connecting…' : 'Join meeting'}</button>
        <div className="lm-actions"><button type="button" onClick={() => runRoomAction(activeRoom.id, 'start')} disabled={!capabilities?.isHost || !!busyId || !created}>Start meeting</button><button type="button" className="lm-danger" onClick={() => runRoomAction(activeRoom.id, 'end')} disabled={!capabilities?.isHost || !!busyId || !live}>End meeting</button><button type="button" className="lm-danger" onClick={() => runRoomAction(activeRoom.id, 'cancel')} disabled={!capabilities?.isHost || !!busyId || !created}>Cancel</button></div>
      </article>
      <article className="lm-card lm-card--participants"><div className="lm-card-head"><div><h2>Participants</h2><p>{participants.length} records</p></div><span className="lm-count">{participants.length}</span></div>{participants.length ? <ul className="lm-list">{participants.map((person) => <li key={person.id}><span className="lm-avatar">{(person.displayName || '?').slice(0, 1).toUpperCase()}</span><span className="lm-person"><b>{person.displayName || person.participantIdentity}</b><small>{person.kind || 'Participant'}{person.isHost ? ' · Host' : ''}</small></span>{capabilities?.canManageParticipants && !person.isHost && !person.removedAtUtc && <button type="button" className="lm-text-danger" onClick={() => removeParticipant(person)}>Remove</button>}</li>)}</ul> : <p className="lm-empty">No participant records yet.</p>}</article>
      {capabilities?.canReadTranscript && <article className="lm-card lm-card--transcript"><div className="lm-card-head"><div><h2>Live transcript</h2><p>Transcript segments returned by the meeting service.</p></div><span className="lm-count">{transcript.length}</span></div>{transcript.length ? <ul className="lm-transcript">{transcript.slice(-12).map((line) => <li key={line.id || line.sequenceNumber}><b>{line.displayName || 'Participant'}</b><p>{line.text}</p><small>{line.language || 'Language unavailable'}</small></li>)}</ul> : <p className="lm-empty">No transcript segments are available yet.</p>}</article>}
      {capabilities?.canUseCopilot && <article className="lm-card lm-card--copilot"><div className="lm-card-head"><div><h2>Meeting Copilot</h2><p>Private assistance based on the meeting context.</p></div><span className="lm-icon lm-jarvis-icon"><img src={jarvisArt} alt="Jarvis"/></span></div><form className="lm-copilot-form" onSubmit={askCopilot}><input value={copilotQuestion} onChange={(e) => setCopilotQuestion(e.target.value)} placeholder="Ask about this meeting…"/><button className="lm-secondary" type="submit" disabled={copilotBusy || copilot?.isBusy || !copilotQuestion.trim()}>{copilotBusy || copilot?.isBusy ? 'Thinking…' : 'Ask'}</button></form><button type="button" className="lm-text-danger" onClick={wrapUpCopilot} disabled={copilotBusy || copilot?.isBusy}>Wrap up meeting Copilot</button>{copilotStatus && <p className="lm-empty" role="status">{copilotStatus}</p>}{copilotAnswer && <div className="lm-suggestion"><span>Jarvis answer</span><p style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}>{copilotAnswer}</p></div>}{copilot?.error && <p className="lm-empty">{copilot.error}</p>}{(copilot?.suggestions || []).filter((item) => !item.done).map((suggestion) => <div className="lm-suggestion" key={suggestion.id}><span>{{ask_client: 'Ask Client', missing: 'Missing', conflict: 'Conflict', reminder: 'Reminder', risk: 'Risk', unverified: 'Unverified'}[suggestion.kind] || 'Suggestion'}</span><p>{suggestion.text}</p>{suggestion.quote && <small dir="auto">“{suggestion.quote}”</small>}
        {suggestion.lines?.length > 0 && <small>Evidence lines: {suggestion.lines.join(', ')}</small>}
        {typeof suggestion.ref?.text === 'string' && suggestion.ref.text && <details>
          <summary>View source evidence</summary>
          <p dir="auto">{suggestion.ref.text}</p>
          {typeof suggestion.ref.where === 'string' && <small>{suggestion.ref.where}</small>}
        </details>}<button type="button" onClick={() => dismissSuggestion(suggestion.id)}>Dismiss</button></div>)}{finalization && <p className="lm-finalization">Finalization: {finalization.processingStatus || 'Pending'}{finalization.captureIncomplete ? ' · Capture incomplete' : ''}</p>}</article>}
      {capabilities?.canManageInvitations && <article className="lm-card lm-card--invitations"><div className="lm-card-head"><div><h2>Guest invitations</h2><p>Create a time-limited public guest link.</p></div><span className="lm-icon">↗</span></div><div className="lm-form-row"><label>Expires in<select value={inviteExpiry} onChange={(e) => setInviteExpiry(e.target.value)}><option value="15">15 minutes</option><option value="60">1 hour</option><option value="240">4 hours</option><option value="1440">24 hours</option></select></label><label>Maximum uses<select value={inviteUses} onChange={(e) => setInviteUses(e.target.value)}><option value="1">1</option><option value="5">5</option><option value="10">10</option><option value="25">25</option></select></label></div><button type="button" className="lm-secondary" disabled={!capabilities?.canManageInvitations || inviteBusy} onClick={createInvite}>{inviteBusy ? 'Creating…' : 'Generate guest link'}</button>{inviteUrl && <div className="lm-copy-row"><input readOnly value={inviteUrl} aria-label="Guest invitation link"/><button type="button" onClick={() => navigator.clipboard?.writeText(inviteUrl)}>Copy</button></div>}{invitations.map((invite) => <div className="lm-invite" key={invite.id}><span>Invitation · {invite.useCount}/{invite.maxUses} uses</span><button type="button" onClick={() => revokeInvite(invite)} disabled={!!invite.revokedAtUtc}>Revoke</button></div>)}</article>}
    </div></section>;

  return <section className="lm-page lm-reference">
    <div className="lm-heading"><div><span className="lm-eyebrow">SYNTRACE COLLABORATION</span><h1>Live meetings</h1><p>Host project meetings, invite guests and keep meeting access under control.</p></div><div className="lm-live-mark"><i/> REAL-TIME WORKSPACE</div></div>
    {error && <div className="lm-alert" role="alert">{error}</div>}
    <form className="lm-create" onSubmit={createRoom}><div className="lm-create-copy"><span className="lm-eyebrow">NEW SESSION</span><h2>Start a focused conversation</h2><p>Create a project-scoped room. The backend remains the source of truth for membership and permissions.</p></div><div className="lm-create-fields"><label>Project<select value={selectedProject} onChange={(e) => setSelectedProject(e.target.value)} required><option value="">Choose a project</option>{availableProjects.map((project) => <option key={projectId(project)} value={projectId(project)}>{projectName(project)}</option>)}</select></label><label>Meeting title<input value={title} onChange={(e) => setTitle(e.target.value)} maxLength={160} placeholder="e.g. Sprint planning" required/></label><button className="lm-primary" type="submit" disabled={!selectedProject || !title.trim() || creating}>{creating ? 'Creating…' : '+ Create meeting'}</button></div></form>
    <div className="lm-list-heading"><div><h2>Recent project meetings</h2><p>Rooms returned by the meeting service.</p></div><button className="lm-refresh" type="button" onClick={refresh} disabled={loading}>↻ Refresh</button></div>
    {loading ? <div className="lm-loading">Loading meeting rooms…</div> : rooms.length ? <div className="lm-room-list">{rooms.map((room) => <article className="lm-room-card" key={room.id}><div className="lm-room-symbol">◉</div><div className="lm-room-main"><h3>{room.title || 'Untitled meeting'}</h3><p>{room.id}</p><div className="lm-room-meta"><span className={`lm-status lm-status--${statusTone(room.status)}`}>{room.status || 'Created'}</span><span>{room.createdAtUtc ? new Date(room.createdAtUtc).toLocaleString() : 'Date unavailable'}</span></div></div><div className="lm-room-actions"><button type="button" className="lm-secondary" onClick={() => openRoom(room)}>Open room</button>{/created|scheduled/i.test(room.status || '') && <button type="button" onClick={() => runRoomAction(room.id, 'start')} disabled={!room.isHost || busyId === room.id}>Start</button>}</div></article>)}</div> : <div className="lm-empty-state"><div>◉</div><h3>No live meetings yet</h3><p>Create the first room for this project. It will appear here after the backend confirms it.</p></div>}
  </section>;
}
