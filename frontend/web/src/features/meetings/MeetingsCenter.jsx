import { checkedConsent, checkedJoin } from './meetingIdentity.js';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  cancelMeetingRoom, createMeetingInvitation, createMeetingRoom, createSecureRequestId, endMeetingRoom,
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
import WorkspaceIcon from '../../components/Workspace/common/WorkspaceIcon.jsx';

const read = (item, camel, pascal) => item?.[camel] ?? item?.[pascal];
const projectId = (item) => String(read(item, 'projectId', 'ProjectId') ?? read(item, 'id', 'Id') ?? '');
const projectName = (item) => String(read(item, 'projectName', 'ProjectName') ?? read(item, 'name', 'Name') ?? projectId(item));
const errorText = (error) => error?.data?.detail || error?.data?.message || error?.message || 'The meeting request could not be completed.';
const statusTone = (status) => /live|started|active/i.test(status || '') ? 'live' : /ended|cancel/i.test(status || '') ? 'muted' : 'pending';
const endedStatus = (status) => /^(ending|ended|cancelled|canceled)$/i.test(status || '');
const formatOffset = (ms) => { const seconds = Math.max(0, Math.floor(ms / 1000)); return `${Math.floor(seconds / 60).toString().padStart(2, '0')}:${(seconds % 60).toString().padStart(2, '0')}`; };
const denied = (error) => [401, 403, 404].includes(error?.status);

export default function MeetingsCenter({ projects = [] }) {
  const availableProjects = useMemo(() => projects.filter((item) => projectId(item)), [projects]);
  const [selectedProject, setSelectedProject] = useState(() => projectId(availableProjects[0]));
  const [rooms, setRooms] = useState([]);
  const [roomPage, setRoomPage] = useState(1);
  const [roomTotal, setRoomTotal] = useState(0);
  const [roomSearch, setRoomSearch] = useState('');
  const [roomTab, setRoomTab] = useState('transcript');
  const [panelsOpen, setPanelsOpen] = useState(true);
  const mediaEpoch = useRef(0);
  const [copied, setCopied] = useState(false);
  const transcriptRef = useRef(null);
  const followTranscript = useRef(true);
  const [following, setFollowing] = useState(true);
  const scrollLatest = () => {
    if (transcriptRef.current) transcriptRef.current.scrollTop = transcriptRef.current.scrollHeight;
    followTranscript.current = true; setFollowing(true);
  };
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
  useEffect(() => {
    if (followTranscript.current && transcriptRef.current) transcriptRef.current.scrollTop = transcriptRef.current.scrollHeight;
  }, [transcript, roomTab]);
  const [copilot, setCopilot] = useState(null);
  const [finalization, setFinalization] = useState(null);
  const [copilotQuestion, setCopilotQuestion] = useState('');
  const [copilotBusy, setCopilotBusy] = useState(false);
  const [copilotAnswer, setCopilotAnswer] = useState('');
  const [copilotStatus, setCopilotStatus] = useState('');
  const [mediaVersion, setMediaVersion] = useState(0);
  const [syncError, setSyncError] = useState('');
  const [leaving, setLeaving] = useState(false);
  const createAttempt = useRef(null);
  const listSequence = useRef(0);
  const reading = useRef(null);
  const transcriptCursor = useRef(0);
  const transcriptRows = useRef([]);
  const copilotRevision = useRef(0);
  const privateEpoch = useRef(0);
  const inviteEpoch = useRef(0);
  const evidenceScope = useRef('');
  const recoveredOperation = useRef('');
  const applyCopilot = useCallback((value) => { if (value.evidenceScopeId !== evidenceScope.current) { evidenceScope.current = value.evidenceScopeId; setCopilotAnswer(''); recoveredOperation.current = ''; } setCopilot(value); }, []);
  const roomSequence = useRef(0);
  const roomIdRef = useRef('');
  const refreshSequence = useRef(0);
  const [reviewSource, setReviewSource] = useState('');
  const [checkingReview, setCheckingReview] = useState(false);
  // A realtime event is a refresh hint, not the authority on permissions or lifecycle.
  // Poll as well: Start/End, transcript and AI finalization must work even without SignalR.
  const readRoom = useCallback(async (id, { force = false } = {}) => {
    if (roomIdRef.current !== id) return;
    const sequence = roomSequence.current;
    if (!force && reading.current?.sequence === sequence) return reading.current.promise;
    const update = ++refreshSequence.current;
    const current = () => sequence === roomSequence.current && update === refreshSequence.current;
    const clearTranscript = () => {
      transcriptCursor.current = 0;
      transcriptRows.current = [];
      setTranscript([]);
    };
    const clearCopilot = () => {
      privateEpoch.current += 1;
      copilotRevision.current += 1;
      setCopilotQuestion('');
      evidenceScope.current = '';
      recoveredOperation.current = '';
      setCopilot(null);
      setCopilotAnswer('');
      setCopilotStatus('');
    };
    const task = (async () => {
      const [room, access] = await Promise.allSettled([getMeetingRoom(id), getMeetingCapabilities(id)]);
      if (!current()) return;
      if (room.status === 'fulfilled') {
        if (room.value.id !== id) { setSyncError('The server returned a different meeting.'); return; }
        setActiveRoom(room.value);
        if (endedStatus(room.value.status)) { mediaEpoch.current += 1; setJoinDetails(null); }
      }
      if (room.status === 'rejected' || access.status === 'rejected') {
        const reason = room.reason || access.reason;
        setSyncError(errorText(reason));
        setCapabilities(null);
        clearTranscript(); clearCopilot();
        inviteEpoch.current += 1;
        setParticipants([]); setInvitations([]); setInviteUrl(''); setFinalization(null); setReviewSource('');
        if (denied(room.reason) || denied(access.reason)) { mediaEpoch.current += 1; setJoinDetails(null); }
        return;
      }
      const rights = access.value;
      setCapabilities(rights);
      setSyncError('');
      if (!rights.canJoin) { mediaEpoch.current += 1; setJoinDetails(null); }
      if (!rights.canReadTranscript) clearTranscript();
      if (!rights.canUseCopilot) clearCopilot();
      if (!rights.canManageInvitations) { inviteEpoch.current += 1; setInvitations([]); setInviteUrl(''); }
      if (!rights.isHost) { setParticipants([]); setFinalization(null); setReviewSource(''); }
      const aiRevision = copilotRevision.current;
      const status = room.value.status.toLowerCase();
      const jobs = [];
      if (rights.isHost) {
        jobs.push(listMeetingParticipants(id).then(value => {
          if (current()) setParticipants(value.items);
        }).catch(error => { if (current()) { setParticipants([]); if (denied(error)) setSyncError(errorText(error)); } }));
        if (status === 'ending' || status === 'ended') jobs.push(getMeetingFinalization(id).then(value => {
          if (current()) setFinalization(value.meetingId === id ? value : null);
        }).catch(error => { if (current()) { setFinalization(null); setSyncError(errorText(error)); } }));
      }
      if (rights.canManageInvitations) jobs.push(listMeetingInvitations(id).then(value => {
        if (current()) setInvitations(value.items);
      }).catch(error => { if (current()) { setInvitations([]); setInviteUrl(''); setSyncError(errorText(error)); } }));
      if (rights.canReadTranscript) jobs.push((async () => {
        // Drain new pages rather than repeatedly showing the first 100 segments.
        for (let page = 0; page < 10 && current(); page += 1) {
          const previous = transcriptCursor.current;
          const result = await getMeetingTranscript(id, previous);
          if (!current()) return;
          const merged = new Map(transcriptRows.current.map(row => [row.sequenceNumber, row]));
          for (const row of result.items) if (row.sequenceNumber > 0) merged.set(row.sequenceNumber, row);
          transcriptRows.current = [...merged.values()].sort((a, b) => a.sequenceNumber - b.sequenceNumber).slice(-500);
          setTranscript(transcriptRows.current);
          transcriptCursor.current = Math.max(previous, result.nextAfter, ...result.items.map(row => row.sequenceNumber));
          if (!result.hasMore || transcriptCursor.current <= previous) break;
        }
      })().catch(error => { if (current()) { if (denied(error)) clearTranscript(); setSyncError(errorText(error)); } }));
      if (rights.canUseCopilot) jobs.push(getMeetingCopilot(id).then(value => {
        if (current() && aiRevision === copilotRevision.current) {
          if (value.meetingId === id) applyCopilot(value);
          else clearCopilot();
        }
      }).catch(error => { if (current() && aiRevision === copilotRevision.current) { clearCopilot(); setSyncError(errorText(error)); } }));
      await Promise.allSettled(jobs);
    })();
    reading.current = { sequence, promise: task };
    try { await task; } finally { if (reading.current?.promise === task) reading.current = null; }
  }, [applyCopilot]);
  const [consentBusy, setConsentBusy] = useState(false);
  useEffect(() => () => { roomSequence.current += 1; }, []);

  useEffect(() => { if (!selectedProject && availableProjects[0]) setSelectedProject(projectId(availableProjects[0])); }, [availableProjects, selectedProject]);

  const refresh = useCallback(async ({ silent = false } = {}) => {
    const seq = ++listSequence.current;
    if (!selectedProject) { setRooms([]); return; }
    if (!silent) { setLoading(true); setError(''); }
    try {
      const result = await listMeetingRooms(selectedProject, roomPage, 50);
      if (seq === listSequence.current) { setRooms(result.items); setRoomTotal(result.totalCount ?? result.items.length); setError(''); }
    } catch (err) { if (seq === listSequence.current) setError(errorText(err)); }
    finally { if (seq === listSequence.current) setLoading(false); }
  }, [selectedProject, roomPage]);
  useEffect(() => {
    setRooms([]);
    void refresh();
    const timer = window.setInterval(() => { void refresh({ silent: true }); }, 15000);
    return () => { window.clearInterval(timer); listSequence.current += 1; };
  }, [refresh]);

  const handleMeetingChanged = useCallback((payload) => {
    const id = String(read(payload, 'meetingId', 'MeetingId') ?? read(payload, 'id', 'Id') ?? '');
    if (id && activeRoom?.id === id) void readRoom(id);
    else void refresh({ silent: true });
  }, [activeRoom?.id, readRoom, refresh]);
  useProjectStatusEvent(PROJECT_HUB_EVENTS.meetingRoomChanged, handleMeetingChanged);
  useEffect(() => {
    const id = activeRoom?.id;
    if (!id) return undefined;
    watchMeeting(id);
    const sync = () => { void readRoom(id); };
    const timer = window.setInterval(sync, 5000);
    window.addEventListener('st:project-status-reconnected', sync);
    window.addEventListener('focus', sync);
    window.addEventListener('online', sync);
    return () => {
      window.clearInterval(timer);
      window.removeEventListener('st:project-status-reconnected', sync);
      window.removeEventListener('focus', sync);
      window.removeEventListener('online', sync);
      unwatchMeeting(id);
    };
  }, [activeRoom?.id, readRoom]);

  const openRoom = async (room) => {
    roomSequence.current += 1;
    roomIdRef.current = room.id;
    privateEpoch.current += 1;
    inviteEpoch.current += 1;
    transcriptCursor.current = 0; transcriptRows.current = []; copilotRevision.current += 1;
    setRoomTab('transcript'); setPanelsOpen(true); setCopied(false); mediaEpoch.current += 1; followTranscript.current = true; setFollowing(true);
    setReviewSource(''); setCheckingReview(false); setActiveRoom(room); setJoinDetails(null); setRoomError(''); setSyncError(''); setConsent(''); setCapabilities(null); setParticipants([]); setInvitations([]); setInviteUrl(''); setCopilotQuestion('');
    setTranscript([]); setCopilot(null); setCopilotAnswer(''); setCopilotStatus(''); evidenceScope.current = ''; recoveredOperation.current = ''; setFinalization(null);
    setConsentBusy(false); setCopilotBusy(false); setInviteBusy(false); setLeaving(false); setBusyId('');
    await readRoom(room.id, { force: true });
  };

  const closeRoom = async () => {
    const id = activeRoom?.id;
    const joined = Boolean(joinDetails);
    mediaEpoch.current += 1;
    roomSequence.current += 1;
    roomIdRef.current = '';
    privateEpoch.current += 1;
    inviteEpoch.current += 1;
    setActiveRoom(null); setJoinDetails(null); setCapabilities(null); setParticipants([]); setInvitations([]); setRoomError(''); setInviteUrl('');
    // Unmount the media panel immediately; the server request must not keep the camera/mic open.
    if (id && joined) {
      try { await leaveMeetingRoom(id); }
      catch (err) { setError('Media closed locally. The server could not confirm departure: ' + errorText(err)); return; }
    }
    void refresh();
  };

  const createRoom = async (event) => {
    event.preventDefault();
    if (!selectedProject || !title.trim() || creating) return;
    const sequence = roomSequence.current;
    setCreating(true); setError('');
    try {
      const trimmed = title.trim();
      if (createAttempt.current?.projectId !== selectedProject || createAttempt.current?.title !== trimmed) {
        createAttempt.current = { projectId: selectedProject, title: trimmed, id: createSecureRequestId() };
      }
      const room = await createMeetingRoom(selectedProject, trimmed, createAttempt.current.id);
      if (!room.id || room.projectId !== selectedProject) throw new Error('The server did not confirm the requested meeting.');
      createAttempt.current = null;
      setTitle(''); void refresh(); if (sequence === roomSequence.current) await openRoom(room);
    } catch (err) { setError(errorText(err)); }
    finally { setCreating(false); }
  };
  const runRoomAction = async (id, action) => {
    const sequence = roomSequence.current;
    setBusyId(id); setError(''); setRoomError('');
    try {
      let updated;
      if (action === 'start') updated = await startMeetingRoom(id);
      if (action === 'cancel') updated = await cancelMeetingRoom(id);
      if (action === 'end') updated = await endMeetingRoom(id);
      if (updated?.id !== id) throw new Error('The meeting lifecycle response did not match this room.');
      if (sequence === roomSequence.current && activeRoom?.id === id) {
        refreshSequence.current += 1;
        setActiveRoom(updated);
        if (endedStatus(updated.status)) { mediaEpoch.current += 1; setJoinDetails(null); }
        void readRoom(id, { force: true });
      }
      void refresh({ silent: true });
    } catch (err) {
      if (sequence === roomSequence.current && activeRoom?.id === id) {
        setRoomError(errorText(err));
        void readRoom(id, { force: true });
      } else setError(errorText(err));
    }
    finally { setBusyId(''); }
  };
  const join = async () => {
    if (!activeRoom || !capabilities?.canJoin || consent === '' || busyId) return;
    const id = activeRoom.id, sequence = roomSequence.current, version = ++mediaEpoch.current;
    setBusyId(id); setRoomError('');
    try {
      const details = await joinMeetingRoom(id, consent === 'yes');
      if (sequence !== roomSequence.current || version !== mediaEpoch.current) return;
      checkedJoin(id, details);
      checkedConsent(details, details.participantId, consent === 'yes');
      setJoinDetails(details);
      setConsent(details.transcriptionConsent === true ? 'yes' : 'no');
      setMediaVersion(v => v + 1);
      void readRoom(id, { force: true });
    } catch (err) { if (sequence === roomSequence.current) setRoomError(errorText(err)); }
    finally { if (sequence === roomSequence.current) setBusyId(''); }
  };
  const leaveEmployeeMeeting = async () => {
    if (!activeRoom || leaving) return;
    const id = activeRoom.id, sequence = roomSequence.current;
    mediaEpoch.current += 1; setLeaving(true); setJoinDetails(null);
    try { await leaveMeetingRoom(id); }
    catch (err) { if (sequence === roomSequence.current) setRoomError('Media closed locally. The server could not confirm departure: ' + errorText(err)); }
    finally { if (sequence === roomSequence.current) { setLeaving(false); void readRoom(id, { force: true }); } }
  };
  const renewMedia = async () => {
    if (!activeRoom || !joinDetails || leaving) return;
    const id = activeRoom.id, sequence = roomSequence.current, version = mediaEpoch.current;
    const next = await rejoinMeetingRoom(id);
    checkedJoin(id, next);
    if (sequence === roomSequence.current && roomIdRef.current === id && version === mediaEpoch.current) { setJoinDetails(next); setConsent(next.transcriptionConsent === true ? 'yes' : 'no'); setMediaVersion(v => v + 1); }
  };
  const changeConsent = async () => {
    if (!activeRoom || !joinDetails || consentBusy || consent === '') return;
    const sequence = roomSequence.current, version = mediaEpoch.current;
    setConsentBusy(true); setRoomError('');
    try {
      const receipt = await updateOwnMeetingConsent(activeRoom.id, consent === 'yes');
      checkedConsent(receipt, joinDetails.participantId, consent === 'yes');
      if (sequence === roomSequence.current && version === mediaEpoch.current) { setJoinDetails(current => current ? { ...current, transcriptionConsent: consent === 'yes' } : current); void readRoom(activeRoom.id, { force: true }); }
    } catch (err) { if (sequence === roomSequence.current) setRoomError(errorText(err)); }
    finally { if (sequence === roomSequence.current) setConsentBusy(false); }
  };
  useEffect(() => {
    const id = activeRoom?.id, operation = copilot?.recoveredAnswerOperationId;
    if (!id || !capabilities?.canUseCopilot || !operation || recoveredOperation.current === operation) return;
    let alive = true; const sequence = roomSequence.current, scope = evidenceScope.current, epoch = privateEpoch.current;
    getRecoveredCopilotAnswer(id, operation).then(result => { if (alive && sequence === roomSequence.current && epoch === privateEpoch.current && scope === evidenceScope.current) { const answer = normalizeCopilotAnswer(result); if (answer) { setCopilotAnswer(answer); recoveredOperation.current = operation; setCopilotStatus('Recovered answer received.'); } } }).catch(() => {});
    return () => { alive = false; };
  }, [activeRoom?.id, capabilities?.canUseCopilot, copilot?.recoveredAnswerOperationId]);
  const runCopilot = async (action, question = '') => {
    if (!activeRoom || !copilot || copilotBusy || copilot.isBusy || !capabilities?.canUseCopilot) return;
    const id = activeRoom.id, sequence = roomSequence.current;
    const epoch = privateEpoch.current, scope = evidenceScope.current;
    const valid = () => sequence === roomSequence.current && epoch === privateEpoch.current;
    copilotRevision.current += 1; setCopilotBusy(true); setRoomError(''); if (question) setCopilotStatus('Sending question…');
    try {
      const access = await getMeetingCapabilities(id);
      if (!valid() || scope !== evidenceScope.current) return;
      if (!access.canUseCopilot) setCapabilities(access);
      if (!access.canUseCopilot) { privateEpoch.current += 1; copilotRevision.current += 1; evidenceScope.current = ''; recoveredOperation.current = ''; setCopilot(null); setCopilotAnswer(''); setCopilotQuestion(''); setCopilotStatus(''); return; }
      const result = await action(id);
      if (!valid() || scope !== evidenceScope.current) return;
      copilotRevision.current += 1;
      if (result.evidenceScopeId !== evidenceScope.current) { evidenceScope.current = result.evidenceScopeId; setCopilotAnswer(''); recoveredOperation.current = ''; }
      setCopilot(current => ({ ...current, suggestions: result.suggestions, evidenceScopeId: result.evidenceScopeId }));
      if (result.answer) setCopilotAnswer(result.answer);
      if (question) { setCopilotQuestion(''); setCopilotStatus(result.answer ? 'Answer received.' : 'No immediate answer. Waiting for the meeting service.'); }
      const updated = await getMeetingCopilot(id);
      if (valid() && updated.meetingId === id && updated.evidenceScopeId === evidenceScope.current) applyCopilot(updated);
    } catch (err) { if (sequence === roomSequence.current) { setRoomError(errorText(err)); if (question) setCopilotStatus('Request could not be confirmed. No automatic resend.'); if (denied(err)) { privateEpoch.current += 1; copilotRevision.current += 1; evidenceScope.current = ''; recoveredOperation.current = ''; setCopilot(null); setCopilotAnswer(''); setCopilotQuestion(''); setCopilotStatus(''); setCapabilities(null); } } }
    finally { if (sequence === roomSequence.current) { copilotRevision.current += 1; setCopilotBusy(false); void readRoom(id, { force: true }); } }
  };
  const askCopilot = event => { event.preventDefault(); const question = copilotQuestion.trim(); if (question) runCopilot(id => askMeetingCopilot(id, question), question); };
  const dismissSuggestion = suggestionId => runCopilot(id => dismissMeetingSuggestion(id, suggestionId));
  const wrapUpCopilot = () => runCopilot(wrapUpMeetingCopilot);
  const createInvite = async () => {
    if (!activeRoom || !capabilities?.canManageInvitations || inviteBusy) return;
    const sequence = roomSequence.current, version = inviteEpoch.current;
    setInviteBusy(true); setRoomError('');
    try {
      const invite = await createMeetingInvitation(activeRoom.id, { expiresInMinutes: Number(inviteExpiry), maxUses: Number(inviteUses) });
      if (sequence !== roomSequence.current || version !== inviteEpoch.current) return;
      if (!invite.invitationToken) throw new Error('The backend did not return an invitation token.');
      const url = buildPublicGuestJoinUrl(invite.invitationToken);
      setInviteUrl(url); setCopied(false);
      setInvitations(current => [invite, ...current.filter(item => item.id !== invite.id)]);
      void readRoom(activeRoom.id, { force: true });
    } catch (err) { if (sequence === roomSequence.current) setRoomError(errorText(err)); }
    finally { if (sequence === roomSequence.current) setInviteBusy(false); }
  };
  const revokeInvite = async (invite) => {
    const sequence = roomSequence.current;
    setRoomError('');
    try { await revokeMeetingInvitation(activeRoom.id, invite.id); if (sequence === roomSequence.current) { setInviteUrl(''); setInvitations(current => current.filter(item => item.id !== invite.id)); void readRoom(activeRoom.id, { force: true }); } }
    catch (err) { if (sequence === roomSequence.current) setRoomError(errorText(err)); }
  };
  const removeParticipant = async (participant) => {
    const sequence = roomSequence.current;
    try { await removeMeetingParticipant(activeRoom.id, participant.id); if (sequence === roomSequence.current) { setParticipants(current => current.filter(item => item.id !== participant.id)); void readRoom(activeRoom.id, { force: true }); } }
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

  const suggestionsCount = (copilot?.suggestions || []).filter(item => !item.done).length;
  const tabs = [
    capabilities?.canReadTranscript && { id: 'transcript', title: 'Transcript', icon: 'chat', count: transcript.length },
    capabilities?.canUseCopilot && { id: 'copilot', title: 'Copilot', icon: 'spark', count: suggestionsCount },
    capabilities?.isHost && { id: 'people', title: 'People', icon: 'users', count: participants.length },
    capabilities?.canManageInvitations && { id: 'invites', title: 'Invite', icon: 'link' },
    joinDetails && { id: 'settings', title: 'Settings', icon: 'settings' },
  ].filter(Boolean);
  const activeTab = tabs.some(tab => tab.id === roomTab) ? roomTab : tabs[0]?.id;
  const controlCard = <article className="lm-card lm-card--controls"><div className="lm-card-head"><div><h2>{joinDetails ? 'Meeting controls' : 'Join this meeting'}</h2><p>Choose whether the transcription service may process your speech.</p></div><span className="lm-icon"><WorkspaceIcon name="settings"/></span></div>
        <div className="lm-consent"><label><input type="radio" name="meeting-consent" value="yes" checked={consent === 'yes'} onChange={() => setConsent('yes')}/> I consent to transcription</label><label><input type="radio" name="meeting-consent" value="no" checked={consent === 'no'} onChange={() => setConsent('no')}/> I do not consent to transcription</label></div>
        <button className="lm-primary" type="button" disabled={leaving || (joinDetails ? consentBusy || consent === '' : !capabilities?.canJoin || consent === '' || !!busyId)} onClick={joinDetails ? changeConsent : join}>{joinDetails ? (consentBusy ? 'Saving…' : 'Update consent') : busyId ? 'Connecting…' : 'Join meeting'}</button>
        {!joinDetails && <div className="lm-actions"><button type="button" onClick={() => runRoomAction(activeRoom.id, 'start')} disabled={!capabilities?.canManageInvitations || !!busyId || !created}>Start meeting</button><button type="button" className="lm-danger" onClick={() => runRoomAction(activeRoom.id, 'end')} disabled={!capabilities?.canManageParticipants || !!busyId || !live}>End meeting</button><button type="button" className="lm-danger" onClick={() => runRoomAction(activeRoom.id, 'cancel')} disabled={!capabilities?.canManageInvitations || !!busyId || !created}>Cancel</button></div>}
      </article>;

  if (activeRoom) return <section className="lm-page lm-reference lm-reference--room">
    <header className="lm-room-header">
      <div className="lm-room-title"><button className="lm-back" onClick={closeRoom} disabled={leaving} type="button">← Back to meetings</button>
      <h1>{activeRoom.title || 'Meeting room'}</h1><div className="lm-room-subtitle"><span className={`lm-status lm-status--${statusTone(activeRoom.status)}`}>{activeRoom.status || 'Created'}</span><span>{projectName(availableProjects.find(p => projectId(p) === activeRoom.projectId)) || 'Project meeting'}</span>{activeRoom.startedAtUtc && <span>Started {new Date(activeRoom.startedAtUtc).toLocaleTimeString([], {hour: '2-digit', minute: '2-digit'})}</span>}</div></div>
      <div className="lm-top-actions">{joinDetails && tabs.length > 0 && <button className="lm-secondary" type="button" aria-pressed={panelsOpen} onClick={() => setPanelsOpen(open => !open)}><WorkspaceIcon name="panel"/>{panelsOpen ? "Hide panels" : "Show panels"}</button>}{capabilities?.canManageInvitations && <button type="button" className="lm-secondary" onClick={() => { setRoomTab('invites'); setPanelsOpen(true); }}><WorkspaceIcon name="link"/> Invite guests</button>}
      {joinDetails && capabilities?.canManageParticipants && live && <button type="button" className="lm-danger" disabled={!!busyId} onClick={() => runRoomAction(activeRoom.id, 'end')}>End meeting</button>}</div>
    </header>
    {roomError && <div className="lm-alert" role="alert">{roomError}</div>}
    {syncError && <div className="lm-alert" role="status">Could not refresh meeting data: {syncError} <button className="lm-secondary" type="button" onClick={() => readRoom(activeRoom.id, { force: true })}>Retry refresh</button></div>}
    <div className={`lm-room-workspace ${joinDetails ? '' : 'is-lobby'} ${!tabs.length || (joinDetails && !panelsOpen) ? 'no-sidebar' : ''}`}>
      <div className="lm-room-primary">
      {joinDetails ? <MeetingRoomPanel key={`${joinDetails.meetingId}:${mediaVersion}`} joinDetails={joinDetails} onLeave={leaveEmployeeMeeting} onRenew={renewMedia} onError={setRoomError}/> : <>
        <div className="lm-lobby-hero"><span className="lm-lobby-symbol"><WorkspaceIcon name="calendar" size={32}/></span><h2>{ended ? 'Meeting ended' : created ? 'Ready to start?' : live ? 'Join the meeting' : activeRoom.status || 'Meeting room'}</h2><p>{ended ? 'Review the analysis once processing is complete.' : created ? 'Start the room, then join with your transcription preference.' : live ? 'Your camera and microphone stay off until you enable them.' : 'Check the meeting status before joining.'}</p></div>
            {ended && capabilities?.isHost && <article className="lm-card lm-review-card">
      <h2>Meeting review</h2>
      <p role="status">{finalization?.processingStatus || 'Waiting for the meeting summary'}</p>
      {finalization?.captureIncomplete && <p role="alert">Part of the recording is missing. Check the transcript before approval.</p>}
      {finalization?.error && <p role="alert">{finalization.error}</p>}
      <button className="lm-primary" type="button" disabled={checkingReview} onClick={checkReview}>
        {checkingReview ? 'Checking…' : canReview(finalization) ? 'Open meeting review' : 'Check analysis status'}
      </button>
    </article>}

        {!endedStatus(activeRoom.status) && controlCard}
      </>}
      </div>
      {tabs.length > 0 && <aside className="lm-room-sidebar" hidden={Boolean(joinDetails && !panelsOpen)}><nav className="lm-room-tabs" aria-label="Meeting panels">
        {tabs.map(tab => <button type="button" key={tab.id} aria-pressed={activeTab === tab.id} onClick={() => setRoomTab(tab.id)} className={activeTab === tab.id ? 'is-active' : ''}><WorkspaceIcon name={tab.icon} size={18}/><span>{tab.title}</span>{tab.count > 0 && <small>{tab.count}</small>}</button>)}
      </nav><div className="lm-panel-body" aria-label={tabs.find(tab => tab.id === activeTab)?.title}>
      {joinDetails && <div hidden={activeTab !== 'settings'}>{controlCard}</div>}
      {capabilities?.isHost && <article className="lm-card lm-card--participants" hidden={activeTab !== "people"}><div className="lm-card-head"><div><h2>Participants</h2><p>{participants.length} records</p></div><span className="lm-count">{participants.length}</span></div>{participants.length ? <ul className="lm-list">{participants.map((person) => <li key={person.id}><span className="lm-avatar">{(person.displayName || '?').slice(0, 1).toUpperCase()}</span><span className="lm-person"><b>{person.displayName || person.participantIdentity}</b><small>{person.removedAtUtc ? 'Removed' : person.kind || 'Participant'}{person.isHost ? ' · Host' : ''}</small></span>{capabilities?.canManageParticipants && !person.isHost && !person.removedAtUtc && <button type="button" className="lm-text-danger" onClick={() => removeParticipant(person)}>Remove</button>}</li>)}</ul> : <p className="lm-empty">No participant records yet.</p>}</article>}
      {capabilities?.canReadTranscript && <article className="lm-card lm-card--transcript" hidden={activeTab !== "transcript"}><div className="lm-card-head"><div><h2>Live transcript</h2><p>Live transcription from the meeting service (consenting speakers only).</p></div><span className="lm-count">{transcript.length}</span></div>{transcript.length ? <ul className="lm-transcript" ref={transcriptRef} onScroll={event => { const el = event.currentTarget; followTranscript.current = el.scrollHeight - el.scrollTop - el.clientHeight < 48; setFollowing(followTranscript.current); }}>{transcript.map((line) => <li key={line.id || line.sequenceNumber}><div className="lm-transcript-meta"><b>{line.displayName || 'Participant'}</b><small>{Number.isFinite(line.startOffsetMs) ? formatOffset(line.startOffsetMs) : ""}</small></div><p dir="auto">{line.text}</p><small>{line.language || 'Language unavailable'}</small></li>)}</ul> : <p className="lm-empty">Waiting for speech from consenting participants and the transcription service.</p>}{!following && <button type="button" className="lm-secondary" onClick={scrollLatest}>Jump to latest</button>}{transcript.length >= 500 && <small>Showing the latest 500 segments.</small>}</article>}
      {capabilities?.canUseCopilot && <article className="lm-card lm-card--copilot" hidden={activeTab !== "copilot"}><div className="lm-card-head"><div><h2>Meeting Copilot</h2><p>Private assistance based on the meeting context.</p><p>{copilot ? `Analyzed ${copilot.analyzedSequence} of ${copilot.transcriptSequence} transcript segments` : 'Waiting for meeting analysis…'}</p></div><span className="lm-icon"><WorkspaceIcon name="spark" size={22}/></span></div><div className="lm-copilot-progress"><progress aria-label="Transcript analysis progress" max={Math.max(1,copilot?.transcriptSequence || 0)} value={copilot?.analyzedSequence || 0}/><small>{copilot?.isBusy ? "Processing…" : copilot?.processingStatus || "Awaiting analysis"}</small></div><form className="lm-copilot-form" onSubmit={askCopilot}><input value={copilotQuestion} onChange={(e) => setCopilotQuestion(e.target.value)} maxLength={400} aria-label="Question for Meeting Copilot" placeholder="Ask about this meeting…"/><button className="lm-secondary" type="submit" disabled={!copilot || copilotBusy || copilot.isBusy || !copilotQuestion.trim()}>{copilotBusy || copilot?.isBusy ? 'Thinking…' : 'Ask'}</button></form><button type="button" className="lm-secondary lm-wrap-button" onClick={wrapUpCopilot} disabled={!copilot || copilotBusy || copilot.isBusy}>Wrap up meeting Copilot</button>{copilotStatus && <p className="lm-empty" role="status">{copilotStatus}</p>}{copilotAnswer && <div className="lm-suggestion"><span>Jarvis answer</span><p style={{whiteSpace:'pre-wrap',overflowWrap:'anywhere'}}>{copilotAnswer}</p></div>}{copilot?.error && <p className="lm-empty">{copilot.error}</p>}<h3 className="lm-suggestions-title">Suggestions <span>{suggestionsCount}</span></h3>{!suggestionsCount && <p className="lm-empty">No outstanding suggestions.</p>}{(copilot?.suggestions || []).filter((item) => !item.done).map((suggestion) => <div className="lm-suggestion" data-kind={suggestion.kind} key={suggestion.id}><span>{{ask_client: 'Ask Client', missing: 'Missing', conflict: 'Conflict', reminder: 'Reminder', risk: 'Risk', unverified: 'Unverified'}[suggestion.kind] || 'Suggestion'}</span><p>{suggestion.text}</p>{suggestion.quote && <small dir="auto">“{suggestion.quote}”</small>}
        {suggestion.lines?.length > 0 && <small>Evidence lines: {suggestion.lines.join(', ')}</small>}
        {typeof suggestion.ref?.text === 'string' && suggestion.ref.text && <details>
          <summary>View source evidence</summary>
          <p dir="auto">{suggestion.ref.text}</p>
          {typeof suggestion.ref.where === 'string' && <small>{suggestion.ref.where}</small>}
        </details>}<button type="button" disabled={copilotBusy || copilot?.isBusy} onClick={() => dismissSuggestion(suggestion.id)}>Dismiss</button></div>)}{finalization && <p className="lm-finalization">Finalization: {finalization.processingStatus || 'Pending'}{finalization.captureIncomplete ? ' · Capture incomplete' : ''}</p>}</article>}
      {capabilities?.canManageInvitations && <article className="lm-card lm-card--invitations" hidden={activeTab !== "invites"}><div className="lm-card-head"><div><h2>Guest invitations</h2><p>Create a time-limited public guest link.</p></div><span className="lm-icon"><WorkspaceIcon name="link"/></span></div><div className="lm-form-row"><label>Expires in<select value={inviteExpiry} onChange={(e) => setInviteExpiry(e.target.value)}><option value="15">15 minutes</option><option value="60">1 hour</option><option value="240">4 hours</option><option value="1440">24 hours</option></select></label><label>Maximum uses<select value={inviteUses} onChange={(e) => setInviteUses(e.target.value)}><option value="1">1</option><option value="5">5</option><option value="10">10</option><option value="25">25</option></select></label></div><button type="button" className="lm-secondary" disabled={!capabilities?.canManageInvitations || inviteBusy} onClick={createInvite}>{inviteBusy ? 'Creating…' : 'Generate guest link'}</button>{inviteUrl && <div className="lm-copy-row"><input readOnly value={inviteUrl} aria-label="Guest invitation link"/><button type="button" onClick={async () => { try { await navigator.clipboard.writeText(inviteUrl); setCopied(true); } catch { setRoomError("Could not copy automatically. Select and copy the link."); } }}>{copied ? "Copied" : "Copy"}</button></div>}{invitations.map((invite) => <div className="lm-invite" key={invite.id}><span><b>{invite.revokedAtUtc ? "Revoked" : invite.expiresAtUtc && new Date(invite.expiresAtUtc) <= new Date() ? "Expired" : "Guest invitation"}</b><small>{invite.useCount}/{invite.maxUses} uses{invite.expiresAtUtc ? " · Expires " + new Date(invite.expiresAtUtc).toLocaleString() : ""}</small></span><button type="button" onClick={() => revokeInvite(invite)} disabled={!!invite.revokedAtUtc}>Revoke</button></div>)}</article>}

      </div></aside>}
    </div>
  </section>;

  const visibleRooms = rooms.filter(room => (room.title || '').toLowerCase().includes(roomSearch.toLowerCase()));
  return <section className="lm-page lm-reference">
    <div className="lm-heading"><div><h1>Live meetings</h1><p>Start a secure video meeting and collaborate with your project team.</p></div></div>
    {error && <div className="lm-alert" role="alert">{error}</div>}
    <form className="lm-create" onSubmit={createRoom}><div className="lm-create-copy"><span className="lm-icon"><WorkspaceIcon name="calendar" size={25}/></span><h2>New meeting</h2><p>Create a room for your project.</p></div><div className="lm-create-fields"><label>Project<select value={selectedProject} onChange={(e) => { setRoomPage(1); setRoomSearch(""); setSelectedProject(e.target.value); }} required><option value="">Choose a project</option>{availableProjects.map((project) => <option key={projectId(project)} value={projectId(project)}>{projectName(project)}</option>)}</select></label><label>Meeting title<input value={title} onChange={(e) => setTitle(e.target.value)} maxLength={160} placeholder="e.g. Sprint planning" required/></label><button className="lm-primary" type="submit" disabled={!selectedProject || !title.trim() || creating}>{creating ? 'Creating…' : '+ Create meeting'}</button></div></form>
    <div className="lm-list-heading"><div><h2>Recent project meetings</h2><p>{roomTotal} meetings in this project</p></div><div className="lm-list-tools"><label className="lm-search"><WorkspaceIcon name="search"/><input aria-label="Search this page" placeholder="Search meetings" value={roomSearch} onChange={event => setRoomSearch(event.target.value)}/></label><button className="lm-refresh" type="button" onClick={refresh} disabled={loading}><WorkspaceIcon name="refresh"/> Refresh</button></div></div>
    {loading ? <div className="lm-loading">Loading meeting rooms…</div> : visibleRooms.length ? <div className="lm-room-list">{visibleRooms.map((room) => <article className="lm-room-card" key={room.id}><div className="lm-room-symbol"><WorkspaceIcon name="calendar" size={23}/></div><div className="lm-room-main"><h3>{room.title || 'Untitled meeting'}</h3><div className="lm-room-meta"><span className={`lm-status lm-status--${statusTone(room.status)}`}>{room.status || 'Created'}</span><span>{room.createdAtUtc ? new Date(room.createdAtUtc).toLocaleString() : 'Date unavailable'}</span></div></div><div className="lm-room-actions"><button type="button" className="lm-secondary" onClick={() => openRoom(room)}>Open room</button>{/created|scheduled/i.test(room.status || '') && <button type="button" onClick={() => runRoomAction(room.id, 'start')} disabled={!room.isHost || busyId === room.id}>Start</button>}</div></article>)}</div> : <div className="lm-empty-state"><div><WorkspaceIcon name="calendar" size={30}/></div><h3>{roomSearch ? "No matching meetings" : "No live meetings yet"}</h3><p>{roomSearch ? "Try another search." : "Create your first meeting for this project."}</p></div>}
    {roomTotal > 50 && <div className="lm-pagination"><button type="button" className="lm-secondary" disabled={roomPage <= 1 || loading} onClick={() => setRoomPage(page => page - 1)}>Previous</button><span>Page {roomPage} of {Math.ceil(roomTotal / 50)}</span><button type="button" className="lm-secondary" disabled={roomPage * 50 >= roomTotal || loading} onClick={() => setRoomPage(page => page + 1)}>Next</button></div>}
  </section>;
}
