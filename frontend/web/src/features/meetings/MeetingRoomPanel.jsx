import { useCallback, useEffect, useRef, useState } from 'react';
import { Room, RoomEvent, Track } from 'livekit-client';
import './live-meetings.css';
import './meeting-reference.css';
import WorkspaceIcon from '../../components/Workspace/common/WorkspaceIcon.jsx';

// Attach once per subscribed track, not every time someone else joins or toggles a device.
function MediaTrack({ track, video, local }) {
  const element = useRef(null);
  useEffect(() => {
    const node = element.current;
    if (!node || !track) return;
    track.attach(node);
    return () => { track.detach(node); };
  }, [track]);
  return video
    ? <video ref={element} autoPlay playsInline muted={local}/>
    : <audio ref={element} autoPlay playsInline/>;
}

// This SDK version exposes dispose(), which also releases global listeners.
const releaseRoom = async (room) => {
  try { await room.dispose(); } catch { try { await room.disconnect(true); } catch { /* already closed */ } }
};

// Backend MeetingTranscriptService issues this exact reserved identity (GUID N format).
export function isTranscriptionWorker(identity, meetingId) {
  const id = String(meetingId || '').replace(/-/g, '').toLowerCase();
  return /^[a-f0-9]{32}$/.test(id) && identity === `transcription-${id}`;
}
const initials = name => name.trim().split(/\s+/).slice(0, 2).map(part => part[0]).join('').toUpperCase() || '?';

function MediaIcon({ kind, off = false, size = 22 }) {
  const shapes = {
    mic: <><rect x="9" y="3" width="6" height="12" rx="3"/><path d="M5 11v1a7 7 0 0 0 14 0v-1M12 19v3M8 22h8"/></>,
    camera: <><rect x="3" y="6" width="13" height="12" rx="2"/><path d="m16 10 5-3v10l-5-3"/></>,
    screen: <><rect x="3" y="4" width="18" height="13" rx="2"/><path d="M8 21h8M12 17v4m-4-10 4-4 4 4M12 7v7"/></>,
    leave: <path d="M5 15v-3c0-4 14-4 14 0v3l-4 1-1-4h-4l-1 4z"/>,
  };
  return <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{shapes[kind]}{off && <path d="M3 3l18 18" strokeWidth="2"/>}</svg>;
}

const readRoster = (room, meetingId) => {
  const people = [room.localParticipant, ...room.remoteParticipants.values()];
  return people.map((participant, index) => {
    const local = index === 0;
    const publications = [...participant.trackPublications.values()];
    const visible = publications.filter(pub => pub.track && !pub.isMuted && (local || pub.isSubscribed));
    return {
      id: participant.identity || 'local',
      name: participant.name || participant.identity || (local ? 'You' : 'Participant'),
      local,
      service: !local && isTranscriptionWorker(participant.identity, meetingId),
      speaking: Boolean(participant.isSpeaking),
      mic: participant.isMicrophoneEnabled,
      camera: visible.find(pub => pub.source === Track.Source.Camera)?.track,
      screens: visible.filter(pub => pub.source === Track.Source.ScreenShare).map(pub => ({ id: pub.trackSid, track: pub.track })),
      audio: local ? [] : visible.filter(pub => pub.kind === Track.Kind.Audio).map(pub => ({ id: pub.trackSid, track: pub.track })),
    };
  });
};

export default function MeetingRoomPanel({ joinDetails, onLeave, onError, onRenew }) {
  const [mediaState, setMediaState] = useState('pending');
  const [message, setMessage] = useState('Joining the live meeting securely…');
  const [roster, setRoster] = useState([]);
  const [micEnabled, setMicEnabled] = useState(false);
  const [cameraEnabled, setCameraEnabled] = useState(false);
  const [screenEnabled, setScreenEnabled] = useState(false);
  const [mediaBusy, setMediaBusy] = useState(false);
  const [audioBlocked, setAudioBlocked] = useState(false);
  const roomRef = useRef(null);
  const generation = useRef(0);
  const mounted = useRef(false);
  const callbacks = useRef({ onError, onRenew });
  const actionLock = useRef(false);
  const connectLock = useRef(false);
  const autoToken = useRef('');
  useEffect(() => { callbacks.current = { onError, onRenew }; }, [onError, onRenew]);

  const resetMedia = useCallback(() => {
    setRoster([]); setMicEnabled(false); setCameraEnabled(false); setScreenEnabled(false); setAudioBlocked(false);
  }, []);

  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
      generation.current += 1;
      actionLock.current = false;
      connectLock.current = false;
      autoToken.current = '';
      const room = roomRef.current;
      roomRef.current = null;
      if (room) void releaseRoom(room);
    };
  }, []);

  const sync = useCallback((room) => {
    if (roomRef.current !== room || !mounted.current) return;
    setRoster(readRoster(room, joinDetails.meetingId));
    setMicEnabled(room.localParticipant.isMicrophoneEnabled);
    setCameraEnabled(room.localParticipant.isCameraEnabled);
    setScreenEnabled(room.localParticipant.isScreenShareEnabled);
    setAudioBlocked(!room.canPlaybackAudio);
  }, [joinDetails.meetingId]);

  const { serverUrl, participantToken } = joinDetails;
  const connect = useCallback(async () => {
    if (connectLock.current || roomRef.current || !mounted.current) return;
    const attempt = ++generation.current;
    const current = () => mounted.current && generation.current === attempt;
    connectLock.current = true;
    setMediaBusy(true); setMediaState('connecting'); setMessage('Establishing secure audio/video connection…');
    callbacks.current.onError?.('');
    let room;
    let initialConnection = true;
    try {
      if (!serverUrl || !participantToken) throw new Error('Missing media credentials. Leave and join again.');
      room = new Room({ adaptiveStream: true, dynacast: true, stopLocalTrackOnUnpublish: true });
      roomRef.current = room;
      const refresh = () => { if (current()) sync(room); };
      const events = [
        RoomEvent.ParticipantConnected, RoomEvent.ParticipantDisconnected, RoomEvent.ParticipantNameChanged,
        RoomEvent.TrackSubscribed, RoomEvent.TrackUnsubscribed, RoomEvent.TrackPublished, RoomEvent.TrackUnpublished,
        RoomEvent.LocalTrackPublished, RoomEvent.LocalTrackUnpublished, RoomEvent.TrackMuted, RoomEvent.TrackUnmuted,
        RoomEvent.AudioPlaybackStatusChanged, RoomEvent.ActiveSpeakersChanged,
      ];
      for (const event of events.filter(Boolean)) room.on(event, refresh);
      room.on(RoomEvent.Reconnecting, () => {
        if (current()) { setMediaState('connecting'); setMessage('Connection interrupted. Reconnecting…'); }
      });
      room.on(RoomEvent.Reconnected, () => {
        if (current()) { setMediaState('connected'); setMessage('You are back in the live meeting.'); refresh(); }
      });
      room.on(RoomEvent.Disconnected, () => {
        if (!current() || initialConnection) return;
        generation.current += 1;
        roomRef.current = null;
        connectLock.current = false; actionLock.current = false;
        setMediaBusy(false); resetMedia(); setMediaState('disconnected');
        setMessage('Media disconnected. Reconnect with fresh meeting credentials, or leave the meeting.');
        void releaseRoom(room);
      });
      await room.connect(serverUrl, participantToken, { autoSubscribe: true });
      if (!current() || roomRef.current !== room) { await releaseRoom(room); return; }
      initialConnection = false;
      refresh();
      setMediaState('connected');
      setMessage('Connected to the live room. Enable your microphone or camera when ready.');
    } catch {
      // Do not display SDK errors that may contain connection URLs or participant credentials.
      if (room) {
        if (roomRef.current === room) roomRef.current = null;
        await releaseRoom(room);
      }
      if (current()) {
        resetMedia();
        setMediaState('error');
        setMessage('LiveKit could not connect. Check the media server, token validity and network, then retry.');
        callbacks.current.onError?.('Meeting media connection failed. Your room may still exist on the server.');
      }
    } finally {
      if (current()) { connectLock.current = false; setMediaBusy(false); }
    }
  }, [serverUrl, participantToken, resetMedia, sync]);

  useEffect(() => {
    if (!participantToken || autoToken.current === participantToken) return;
    // Defer one tick so StrictMode cleanup never leaves a competing connection.
    const timer = window.setTimeout(() => {
      autoToken.current = participantToken;
      void connect();
    }, 0);
    return () => window.clearTimeout(timer);
  }, [participantToken, connect]);

  const setDevice = async (kind) => {
    const room = roomRef.current;
    if (!room || mediaState !== 'connected' || actionLock.current || connectLock.current) return;
    const current = () => mounted.current && roomRef.current === room;
    actionLock.current = true; setMediaBusy(true); callbacks.current.onError?.('');
    try {
      const local = room.localParticipant;
      let publication;
      if (kind === 'microphone') publication = await local.setMicrophoneEnabled(!local.isMicrophoneEnabled);
      if (kind === 'camera') publication = await local.setCameraEnabled(!local.isCameraEnabled);
      if (kind === 'screen') publication = await local.setScreenShareEnabled(!local.isScreenShareEnabled);
      if (current()) sync(room);
      else publication?.track?.stop(); // the user left while a browser permission prompt was pending
    } catch {
      if (current()) {
        sync(room);
        callbacks.current.onError?.(kind === 'screen'
          ? 'Screen sharing could not start. Check browser support and permissions.'
          : 'Device could not be enabled. Check browser permissions and whether the device is available.');
      }
    } finally {
      if (current()) { actionLock.current = false; setMediaBusy(false); }
    }
  };

  const retry = async () => {
    if (actionLock.current || connectLock.current || roomRef.current) return;
    if (!callbacks.current.onRenew) { void connect(); return; }
    actionLock.current = true; setMediaBusy(true);
    try { await callbacks.current.onRenew(); }
    catch (error) { if (mounted.current) setMessage(error?.message || 'Could not renew media access.'); }
    finally { if (mounted.current) { actionLock.current = false; setMediaBusy(false); } }
  };

  const disconnect = async () => {
    generation.current += 1;
    const room = roomRef.current;
    roomRef.current = null;
    resetMedia(); setMediaState('disconnected');
    setMessage('You disconnected from media. The meeting itself remains active.');
    setMediaBusy(true); connectLock.current = true;
    if (room) await releaseRoom(room);
    if (mounted.current) { setMediaBusy(false); connectLock.current = false; actionLock.current = false; }
  };

  const connected = mediaState === 'connected';
  const people = roster.filter(person => !person.service);
  const captureConnected = roster.some(person => person.service);
  const shares = people.flatMap(person => person.screens.map(share => ({ ...share, person })));
  const controls = [
    { kind: 'microphone', icon: 'mic', active: micEnabled, label: micEnabled ? 'Mute microphone' : 'Enable microphone', caption: micEnabled ? 'Mic on' : 'Mic off' },
    { kind: 'camera', icon: 'camera', active: cameraEnabled, label: cameraEnabled ? 'Turn camera off' : 'Turn camera on', caption: cameraEnabled ? 'Camera on' : 'Camera off' },
    { kind: 'screen', icon: 'screen', active: screenEnabled, label: screenEnabled ? 'Stop sharing' : 'Share screen', caption: screenEnabled ? 'Sharing' : 'Share' },
  ];
  return <div className={`lm-media-room lm-reference is-${mediaState}`}>
    <div className="lm-media-main">
      <div className="lm-media-stage">
        <div className="lm-stage-topbar">
          <span className={`lm-connection ${mediaState}`} role="status"><i/>{connected ? 'Connected securely' : mediaState === 'connecting' ? 'Connecting' : mediaState === 'error' ? 'Connection error' : 'Not connected'}</span>
          {connected && <span className="lm-stage-count"><WorkspaceIcon name="users" size={16}/>{people.length} connected participant{people.length === 1 ? '' : 's'}</span>}
        </div>
        {connected ? <>
          <div className={`lm-video-grid ${shares.length ? 'has-share' : ''} ${people.length === 1 && !shares.length ? 'is-solo' : people.length === 2 && !shares.length ? 'is-pair' : ''}`}>
            {shares.map(({person, id, track}) => <div className="lm-video-tile lm-screen-share" key={`${person.id}:${id}`}>
              <MediaTrack track={track} video local={person.local}/><div className="lm-tile-label"><MediaIcon kind="screen" size={15}/>{person.name} · Screen share</div>
            </div>)}
            {people.map(person => <div className={`lm-video-tile ${person.speaking ? 'is-speaking' : ''}`} key={person.id}>
              {person.camera ? <MediaTrack track={person.camera} video local={person.local}/> : <div className="lm-camera-placeholder"><b>{initials(person.name)}</b><small>Camera off</small></div>}
              <div className="lm-tile-label"><span>{person.name}{person.local ? ' (You)' : ''}</span><MediaIcon kind="mic" off={!person.mic} size={16}/></div>
            </div>)}
          </div>
          <div className="lm-stage-status"><span><WorkspaceIcon name="spark" size={15}/>{captureConnected ? 'Transcription service connected' : 'Transcription service not connected'}</span><span>{joinDetails.transcriptionConsent === true ? 'Transcription allowed by you' : joinDetails.transcriptionConsent === false ? 'Transcription declined' : 'Consent unconfirmed'}</span></div>
        </> : <div className="lm-media-wait">
          <div className="lm-wait-icon"><MediaIcon kind="camera" size={35}/></div>
          <h2>{mediaState === 'error' ? 'Unable to connect' : mediaState === 'connecting' || mediaState === 'pending' ? 'Joining your meeting' : 'Media disconnected'}</h2>
          <p>{message}</p>
          <button className="lm-primary" type="button" onClick={retry} disabled={mediaBusy || mediaState === 'connecting'}>{mediaState === 'connecting' || mediaBusy ? 'Connecting…' : 'Reconnect to meeting'}</button>
        </div>}
      </div>
      <div className="lm-device-controls" aria-label="Call controls">
        {controls.map(control => <button key={control.kind} type="button" className={`lm-device-button ${control.active ? 'is-on' : ''}`} aria-pressed={control.active} aria-label={control.label} title={control.label} disabled={!connected || mediaBusy} onClick={() => setDevice(control.kind)}><MediaIcon kind={control.icon} off={control.kind !== 'screen' && !control.active}/><span aria-hidden="true">{control.caption}</span></button>)}
        <div className="lm-control-divider"/>
        <button type="button" className="lm-device-button lm-leave-button" onClick={onLeave} title="Leave meeting"><MediaIcon kind="leave"/><span>Leave meeting</span></button>
      </div>
      {audioBlocked && connected && <div className="lm-audio-banner" role="status"><span>Your browser blocked meeting audio.</span><button type="button" className="lm-secondary" onClick={async () => {
        try { await roomRef.current?.startAudio(); if (roomRef.current) sync(roomRef.current); } catch { setAudioBlocked(true); }
      }}>Enable meeting audio</button></div>}
      <div className="lm-audio-tracks">{roster.flatMap(person => person.audio.map(entry => <MediaTrack key={`${person.id}:${entry.id}`} track={entry.track}/>))}</div>
    </div>
    <details className="lm-session-details"><summary>Connection details</summary><div className="lm-detail-grid"><span>Meeting ID</span><code>{joinDetails.meetingId}</code><span>Participant</span><code>{joinDetails.displayName || joinDetails.participantIdentity || joinDetails.participantId}</code><span>Transcription consent</span><b>{joinDetails.transcriptionConsent === true ? 'Consented' : joinDetails.transcriptionConsent === false ? 'Declined' : 'Unconfirmed'}</b><span>Media status</span><b>{mediaState}</b></div>{connected && <button className="lm-secondary" type="button" onClick={disconnect} disabled={mediaBusy}>Disconnect media</button>}<p>Disconnecting media or leaving does not end the meeting.</p></details>
  </div>;
}
