import { useCallback, useEffect, useRef, useState } from 'react';
import { Room, RoomEvent, Track } from 'livekit-client';
import './live-meetings.css';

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

const readRoster = (room) => {
  const people = [room.localParticipant, ...room.remoteParticipants.values()];
  return people.map((participant, index) => {
    const local = index === 0;
    const publications = [...participant.trackPublications.values()];
    const visible = publications.filter(pub => pub.track && !pub.isMuted && (local || pub.isSubscribed));
    return {
      id: participant.identity || 'local',
      name: participant.name || participant.identity || (local ? 'You' : 'Participant'),
      local,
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
    setRoster(readRoster(room));
    setMicEnabled(room.localParticipant.isMicrophoneEnabled);
    setCameraEnabled(room.localParticipant.isCameraEnabled);
    setScreenEnabled(room.localParticipant.isScreenShareEnabled);
    setAudioBlocked(!room.canPlaybackAudio);
  }, []);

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
        RoomEvent.AudioPlaybackStatusChanged,
      ];
      for (const event of events) room.on(event, refresh);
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
  return <div className={`lm-media-room lm-reference is-${mediaState}`}>
    <div className="lm-media-main">
      <div className="lm-media-stage">
        <div className="lm-stage-topbar">
          <span className="lm-stage-live">{connected && <i/>}{connected ? 'LIVE MEETING' : 'MEETING MEDIA'}</span>
          <span className="lm-stage-count">{connected ? `${roster.length} connected participant${roster.length === 1 ? '' : 's'}` : 'Media not connected'}</span>
        </div>
        {connected ? <div className="lm-video-grid">
          {roster.flatMap(person => person.screens.map(share => <div className="lm-video-tile lm-screen-share" key={`${person.id}:${share.id}`}>
            <MediaTrack track={share.track} video local={person.local}/><span>{person.name} · Screen share</span>
          </div>))}
          {roster.map(person => <div className="lm-video-tile" key={person.id}>
            {person.camera ? <MediaTrack track={person.camera} video local={person.local}/> : <div className="lm-camera-placeholder"><b>{person.name.slice(0, 2).toUpperCase()}</b></div>}
            <span>{person.name}{person.local ? ' · You' : ''}{!person.mic ? ' · Muted' : ''}</span>
          </div>)}
        </div> : <div className="lm-media-orb" aria-hidden="true">◉</div>}
        <span className={`lm-media-state lm-media-state--${mediaState}`} role="status">{connected ? 'Connected securely' : mediaState === 'connecting' ? 'Connecting' : mediaState === 'error' ? 'Connection error' : 'Not connected'}</span>
        <h2 className={connected ? "lm-connected-title" : undefined}>{connected ? 'You’re in the meeting' : mediaState === 'error' ? 'Unable to connect to meeting media' : 'Join the live conversation'}</h2><p className={connected ? "lm-connected-message" : undefined}>{message}</p>
        {!connected ? <div className="lm-connect-actions"><button className="lm-primary" type="button" onClick={retry} disabled={mediaBusy || mediaState === 'connecting'}>{mediaState === 'connecting' || mediaBusy ? 'Connecting…' : 'Reconnect to meeting'}</button></div>
          : <div className="lm-device-controls">
            <button type="button" className={micEnabled ? 'is-on' : ''} aria-pressed={micEnabled} onClick={() => setDevice('microphone')} disabled={mediaBusy}>{micEnabled ? 'Mute microphone' : 'Enable microphone'}</button>
            <button type="button" className={cameraEnabled ? 'is-on' : ''} aria-pressed={cameraEnabled} onClick={() => setDevice('camera')} disabled={mediaBusy}>{cameraEnabled ? 'Turn camera off' : 'Turn camera on'}</button>
            <button type="button" className={screenEnabled ? 'is-on' : ''} aria-pressed={screenEnabled} onClick={() => setDevice('screen')} disabled={mediaBusy}>{screenEnabled ? 'Stop sharing' : 'Share screen'}</button>
            <button type="button" className="is-danger" onClick={disconnect} disabled={mediaBusy}>Disconnect media</button>
          </div>}
      </div>
      {audioBlocked && connected && <button type="button" className="lm-secondary" onClick={async () => {
        try { await roomRef.current?.startAudio(); if (roomRef.current) sync(roomRef.current); } catch { setAudioBlocked(true); }
      }}>Enable meeting audio</button>}
      <div className="lm-audio-tracks">{roster.flatMap(person => person.audio.map(entry => <MediaTrack key={`${person.id}:${entry.id}`} track={entry.track}/>))}</div>
    </div>
    <details className="lm-session-details"><summary>Connection details</summary><span>Meeting ID</span><code>{joinDetails.meetingId}</code><span>Participant</span><code>{joinDetails.displayName || joinDetails.participantIdentity || joinDetails.participantId}</code><span>Transcription consent</span><b>{joinDetails.transcriptionConsent === true ? 'Consented' : joinDetails.transcriptionConsent === false ? 'Declined' : 'Recorded by server'}</b><span>Media status</span><b className={`lm-session-status is-${mediaState}`}>{mediaState}</b></details>
    <div className="lm-room-footer"><p>Leaving or disconnecting does not end the meeting.</p><button type="button" className="lm-secondary" onClick={onLeave}>Leave meeting</button></div>
  </div>;
}
