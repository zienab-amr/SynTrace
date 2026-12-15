import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  cancelMeetingRoom, createMeetingInvitation, createMeetingRoom, endMeetingRoom,
  getMeetingCapabilities, getMeetingCopilot, getMeetingFinalization, getMeetingRoom, getMeetingTranscript, joinMeetingRoom, leaveMeetingRoom, listMeetingInvitations, listMeetingParticipants,
  listMeetingRooms, normalizeJoinResponse, removeMeetingParticipant, startMeetingRoom,
  revokeMeetingInvitation, wrapUpMeetingCopilot,
} from './meetingRoomService.js';
import { buildPublicGuestJoinUrl } from './guestLink.js';
import { useProjectStatusEvent } from '../../realtime/RealtimeProvider.jsx';
import { PROJECT_HUB_EVENTS } from '../../realtime/hubContract.js';
import { unwatchMeeting, watchMeeting } from '../../realtime/projectStatusRealtimeClient.js';
import MeetingRoomPanel from './MeetingRoomPanel.jsx';
import './live-meetings.css';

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
    refresh();
    if (id && activeRoom?.id === id) {
      Promise.allSettled([getMeetingRoom(id), listMeetingParticipants(id), getMeetingTranscript(id), getMeetingCopilot(id), getMeetingFinalization(id)]).then(([room, people, lines, assistant, finalState]) => {
        if (room.status === 'fulfilled') setActiveRoom(room.value);
        if (people.status === 'fulfilled') setParticipants(people.value.items);
        if (lines.status === 'fulfilled') setTranscript(lines.value.items);
        if (assistant.status === 'fulfilled') setCopilot(assistant.value);
        if (finalState.status === 'fulfilled') setFinalization(finalState.value);
      });
    }
  }, [activeRoom?.id, refresh]);
  useProjectStatusEvent(PROJECT_HUB_EVENTS.meetingRoomChanged, handleMeetingChanged);
  useEffect(() => {
    if (!activeRoom?.id) return undefined;
    watchMeeting(activeRoom.id);
    return () => { unwatchMeeting(activeRoom.id); };
  }, [activeRoom?.id]);

  const openRoom = async (room) => {
    setActiveRoom(room); setJoinDetails(null); setRoomError(''); setConsent('');
    setTranscript([]); setCopilot(null); setFinalization(null);
    const results = await Promise.allSettled([
      getMeetingCapabilities(room.id), listMeetingParticipants(room.id), listMeetingInvitations(room.id),
      getMeetingTranscript(room.id), getMeetingCopilot(room.id), getMeetingFinalization(room.id),
    ]);
    if (results[0].status === 'fulfilled') setCapabilities(results[0].value); else setRoomError(errorText(results[0].reason));
    if (results[1].status === 'fulfilled') setParticipants(results[1].value.items);
    if (results[2].status === 'fulfilled') setInvitations(results[2].value.items);
    if (results[3].status === 'fulfilled') setTranscript(results[3].value.items);
    if (results[4].status === 'fulfilled') setCopilot(results[4].value);
    if (results[5].status === 'fulfilled') setFinalization(results[5].value);
  };
  const closeRoom = async () => { if (activeRoom?.id) { try { if (joinDetails) await leaveMeetingRoom(activeRoom.id); } catch (err) { setRoomError(errorText(err)); return; } } setActiveRoom(null); setJoinDetails(null); setCapabilities(null); setParticipants([]); setInvitations([]); setRoomError(''); setInviteUrl(''); refresh(); };

  const createRoom = async (event) => {
    event.preventDefault();
    if (!selectedProject || !title.trim() || creating) return;
    setCreating(true); setError('');
    try {
      const requestId = secureId();
      const room = await createMeetingRoom(selectedProject, title.trim(), requestId);
      setTitle(''); await refresh(); await openRoom(room);
    } catch (err) { setError(errorText(err)); }
    finally { setCreating(false); }
  };
  const runRoomAction = async (id, action) => {
    setBusyId(id); setError('');
    try {
      if (action === 'start') await startMeetingRoom(id);
      if (action === 'cancel') await cancelMeetingRoom(id);
      if (action === 'end') await endMeetingRoom(id);
      await refresh();
      if (activeRoom?.id === id) {
        const updated = await (await import('./meetingRoomService.js')).getMeetingRoom(id);
        setActiveRoom(updated);
      }
    } catch (err) { setError(errorText(err)); }
    finally { setBusyId(''); }
  };
  const join = async () => {
    if (!activeRoom || consent === '') { setRoomError('Choose whether you consent to meeting transcription before joining.'); return; }
    setBusyId(activeRoom.id); setRoomError('');
    try { setJoinDetails(normalizeJoinResponse(await joinMeetingRoom(activeRoom.id, consent === 'yes'))); }
    catch (err) { setRoomError(errorText(err)); }
    finally { setBusyId(''); }
  };
  const leaveEmployeeMeeting = async () => {
    if (!activeRoom) return;
    try { await leaveMeetingRoom(activeRoom.id); setJoinDetails(null); }
    catch (err) { setRoomError(errorText(err)); }
  };
  const askCopilot = async (event) => {
    event.preventDefault(); if (!activeRoom || !copilotQuestion.trim() || copilotBusy) return;
    setCopilotBusy(true); setRoomError('');
    try { setCopilot(await (await import('./meetingRoomService.js')).askMeetingCopilot(activeRoom.id, copilotQuestion.trim())); setCopilotQuestion(''); }
    catch (err) { setRoomError(errorText(err)); } finally { setCopilotBusy(false); }
  };
  const dismissSuggestion = async (suggestionId) => { try { setCopilot(await (await import('./meetingRoomService.js')).dismissMeetingSuggestion(activeRoom.id, suggestionId)); } catch (err) { setRoomError(errorText(err)); } };
  const wrapUpCopilot = async () => { if (!activeRoom || copilotBusy) return; setCopilotBusy(true); setRoomError(''); try { setCopilot(await wrapUpMeetingCopilot(activeRoom.id)); setFinalization(await getMeetingFinalization(activeRoom.id)); } catch (err) { setRoomError(errorText(err)); } finally { setCopilotBusy(false); } };
  const createInvite = async () => {
    if (!activeRoom) return;
    setInviteBusy(true); setRoomError('');
    try {
      const invite = await createMeetingInvitation(activeRoom.id, { expiresInMinutes: Number(inviteExpiry), maxUses: Number(inviteUses) });
      if (!invite.invitationToken) throw new Error('The backend did not return an invitation token.');
      const url = buildPublicGuestJoinUrl(invite.invitationToken);
      setInviteUrl(url);
      setInvitations((current) => [invite, ...current]);
    } catch (err) { setRoomError(errorText(err)); }
    finally { setInviteBusy(false); }
  };
  const revokeInvite = async (invite) => {
    setRoomError('');
    try { await revokeMeetingInvitation(activeRoom.id, invite.id); setInvitations((current) => current.filter((item) => item.id !== invite.id)); }
    catch (err) { setRoomError(errorText(err)); }
  };
  const removeParticipant = async (participant) => {
    try { await removeMeetingParticipant(activeRoom.id, participant.id); setParticipants((current) => current.filter((item) => item.id !== participant.id)); }
    catch (err) { setRoomError(errorText(err)); }
  };

  if (activeRoom) return <section className="lm-page">
    <button className="lm-back" onClick={closeRoom} type="button">← Back to meetings</button>
    <div className="lm-heading"><div><span className="lm-eyebrow">LIVE SESSION</span><h1>{activeRoom.title || 'Meeting room'}</h1><p>Manage access, participants and the live session lifecycle.</p></div><span className={`lm-status lm-status--${statusTone(activeRoom.status)}`}>{activeRoom.status || 'Created'}</span></div>
    {roomError && <div className="lm-alert" role="alert">{roomError}</div>}
    {joinDetails ? <MeetingRoomPanel joinDetails={joinDetails} onLeave={leaveEmployeeMeeting} onError={setRoomError}/> : <div className="lm-grid">
      <article className="lm-card lm-card--wide"><div className="lm-card-head"><div><h2>Join this meeting</h2><p>Transcription consent is required as an explicit choice.</p></div><span className="lm-icon">◉</span></div>
        <div className="lm-consent"><label><input type="radio" name="meeting-consent" value="yes" checked={consent === 'yes'} onChange={() => setConsent('yes')}/> I consent to transcription</label><label><input type="radio" name="meeting-consent" value="no" checked={consent === 'no'} onChange={() => setConsent('no')}/> I do not consent to transcription</label></div>
        <button className="lm-primary" type="button" disabled={!capabilities?.canJoin || consent === '' || !!busyId} onClick={join}>{busyId ? 'Connecting…' : 'Join meeting'}</button>
        <div className="lm-actions"><button type="button" onClick={() => runRoomAction(activeRoom.id, 'start')} disabled={!capabilities?.isHost || !!busyId}>Start meeting</button><button type="button" className="lm-danger" onClick={() => runRoomAction(activeRoom.id, 'end')} disabled={!capabilities?.isHost || !!busyId}>End meeting</button><button type="button" className="lm-danger" onClick={() => runRoomAction(activeRoom.id, 'cancel')} disabled={!capabilities?.isHost || !!busyId}>Cancel</button></div>
      </article>
      <article className="lm-card"><div className="lm-card-head"><div><h2>Participants</h2><p>{participants.length} records</p></div><span className="lm-count">{participants.length}</span></div>{participants.length ? <ul className="lm-list">{participants.map((person) => <li key={person.id}><span className="lm-avatar">{(person.displayName || '?').slice(0, 1).toUpperCase()}</span><span className="lm-person"><b>{person.displayName || person.participantIdentity}</b><small>{person.kind || 'Participant'}{person.isHost ? ' · Host' : ''}</small></span>{capabilities?.canManageParticipants && !person.isHost && !person.removedAtUtc && <button type="button" className="lm-text-danger" onClick={() => removeParticipant(person)}>Remove</button>}</li>)}</ul> : <p className="lm-empty">No participant records yet.</p>}</article>
      {capabilities?.canReadTranscript && <article className="lm-card"><div className="lm-card-head"><div><h2>Live transcript</h2><p>Transcript segments returned by the meeting service.</p></div><span className="lm-count">{transcript.length}</span></div>{transcript.length ? <ul className="lm-transcript">{transcript.slice(-12).map((line) => <li key={line.id || line.sequenceNumber}><b>{line.displayName || 'Participant'}</b><p>{line.text}</p><small>{line.language || 'Language unavailable'}</small></li>)}</ul> : <p className="lm-empty">No transcript segments are available yet.</p>}</article>}
      {capabilities?.canUseCopilot && <article className="lm-card"><div className="lm-card-head"><div><h2>Meeting Copilot</h2><p>Private assistance based on the meeting context.</p></div><span className="lm-icon">✦</span></div><form className="lm-copilot-form" onSubmit={askCopilot}><input value={copilotQuestion} onChange={(e) => setCopilotQuestion(e.target.value)} placeholder="Ask about this meeting…"/><button className="lm-secondary" type="submit" disabled={copilotBusy || !copilotQuestion.trim()}>{copilotBusy ? 'Thinking…' : 'Ask'}</button></form><button type="button" className="lm-text-danger" onClick={wrapUpCopilot} disabled={copilotBusy}>Wrap up meeting Copilot</button>{copilot?.error && <p className="lm-empty">{copilot.error}</p>}{(copilot?.suggestions || []).map((suggestion) => <div className="lm-suggestion" key={suggestion.id}><span>{suggestion.kind || 'Suggestion'}</span><p>{suggestion.text}</p>{suggestion.quote && <small>“{suggestion.quote}”</small>}<button type="button" onClick={() => dismissSuggestion(suggestion.id)}>Dismiss</button></div>)}{finalization && <p className="lm-finalization">Finalization: {finalization.processingStatus || 'Pending'}{finalization.captureIncomplete ? ' · Capture incomplete' : ''}</p>}</article>}
      {capabilities?.canManageInvitations && <article className="lm-card"><div className="lm-card-head"><div><h2>Guest invitations</h2><p>Create a time-limited public guest link.</p></div><span className="lm-icon">↗</span></div><div className="lm-form-row"><label>Expires in<select value={inviteExpiry} onChange={(e) => setInviteExpiry(e.target.value)}><option value="15">15 minutes</option><option value="60">1 hour</option><option value="240">4 hours</option><option value="1440">24 hours</option></select></label><label>Maximum uses<select value={inviteUses} onChange={(e) => setInviteUses(e.target.value)}><option value="1">1</option><option value="5">5</option><option value="10">10</option><option value="25">25</option></select></label></div><button type="button" className="lm-secondary" disabled={!capabilities?.canManageInvitations || inviteBusy} onClick={createInvite}>{inviteBusy ? 'Creating…' : 'Generate guest link'}</button>{inviteUrl && <div className="lm-copy-row"><input readOnly value={inviteUrl} aria-label="Guest invitation link"/><button type="button" onClick={() => navigator.clipboard?.writeText(inviteUrl)}>Copy</button></div>}{invitations.map((invite) => <div className="lm-invite" key={invite.id}><span>Invitation · {invite.useCount}/{invite.maxUses} uses</span><button type="button" onClick={() => revokeInvite(invite)} disabled={!!invite.revokedAtUtc}>Revoke</button></div>)}</article>}
    </div>}</section>;

  return <section className="lm-page">
    <div className="lm-heading"><div><span className="lm-eyebrow">SYNTRACE COLLABORATION</span><h1>Live meetings</h1><p>Host project meetings, invite guests and keep meeting access under control.</p></div><div className="lm-live-mark"><i/> REAL-TIME WORKSPACE</div></div>
    {error && <div className="lm-alert" role="alert">{error}</div>}
    <form className="lm-create" onSubmit={createRoom}><div className="lm-create-copy"><span className="lm-eyebrow">NEW SESSION</span><h2>Start a focused conversation</h2><p>Create a project-scoped room. The backend remains the source of truth for membership and permissions.</p></div><div className="lm-create-fields"><label>Project<select value={selectedProject} onChange={(e) => setSelectedProject(e.target.value)} required><option value="">Choose a project</option>{availableProjects.map((project) => <option key={projectId(project)} value={projectId(project)}>{projectName(project)}</option>)}</select></label><label>Meeting title<input value={title} onChange={(e) => setTitle(e.target.value)} maxLength={160} placeholder="e.g. Sprint planning" required/></label><button className="lm-primary" type="submit" disabled={!selectedProject || !title.trim() || creating}>{creating ? 'Creating…' : '+ Create meeting'}</button></div></form>
    <div className="lm-list-heading"><div><h2>Recent project meetings</h2><p>Rooms returned by the meeting service.</p></div><button className="lm-refresh" type="button" onClick={refresh} disabled={loading}>↻ Refresh</button></div>
    {loading ? <div className="lm-loading">Loading meeting rooms…</div> : rooms.length ? <div className="lm-room-list">{rooms.map((room) => <article className="lm-room-card" key={room.id}><div className="lm-room-symbol">◉</div><div className="lm-room-main"><h3>{room.title || 'Untitled meeting'}</h3><p>{room.id}</p><div className="lm-room-meta"><span className={`lm-status lm-status--${statusTone(room.status)}`}>{room.status || 'Created'}</span><span>{room.createdAtUtc ? new Date(room.createdAtUtc).toLocaleString() : 'Date unavailable'}</span></div></div><div className="lm-room-actions"><button type="button" className="lm-secondary" onClick={() => openRoom(room)}>Open room</button>{/created|scheduled/i.test(room.status || '') && <button type="button" onClick={() => runRoomAction(room.id, 'start')} disabled={busyId === room.id}>Start</button>}</div></article>)}</div> : <div className="lm-empty-state"><div>◉</div><h3>No live meetings yet</h3><p>Create the first room for this project. It will appear here after the backend confirms it.</p></div>}
  </section>;
}
