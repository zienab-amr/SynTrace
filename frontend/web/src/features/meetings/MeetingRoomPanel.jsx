import { useCallback, useEffect, useRef, useState } from 'react';
import { Room, RoomEvent } from 'livekit-client';
import './live-meetings.css';

export default function MeetingRoomPanel({ joinDetails, onLeave, onError, onRenew }) {
  const [mediaState, setMediaState] = useState('pending');
  const [message, setMessage] = useState('Joining the live meeting securely…');
  const [tracks, setTracks] = useState([]);
  const [micEnabled, setMicEnabled] = useState(false);
  const [cameraEnabled, setCameraEnabled] = useState(false);
  const [screenEnabled, setScreenEnabled] = useState(false);
  const [mediaBusy, setMediaBusy] = useState(false);
  const [audioBlocked, setAudioBlocked] = useState(false);
  const [participantCount, setParticipantCount] = useState(1);
  const roomRef = useRef(null);
  const mounted = useRef(true);
  const trackElements = useRef(new Map());
  const connectLock = useRef(false);
  const generation = useRef(0);
  const autoConnectToken = useRef('');

  useEffect(() => {
    mounted.current = true;
    return () => {
    mounted.current = false;
    generation.current += 1;
    connectLock.current = false;
    autoConnectToken.current = '';
    const room = roomRef.current;
    roomRef.current = null;
    if (room) room.disconnect().catch(() => {});
    };
  }, []);

  useEffect(() => {
    const attached = [];
    tracks.forEach((entry) => {
      const element = trackElements.current.get(entry.key);
      if (element && entry.track) {
        try { entry.track.attach(element); attached.push([entry.track, element]); } catch { /* A track can be detached during a room transition. */ }
      }
    });
    return () => attached.forEach(([track, element]) => { try { track.detach(element); } catch { /* Already detached. */ } });
  }, [tracks]);

  const connect = useCallback(async () => {
    if (connectLock.current || roomRef.current) return;
    const attempt = ++generation.current;
    const isCurrent = () => mounted.current && generation.current === attempt;
    connectLock.current = true;
    setMediaBusy(true); setMediaState('connecting'); onError?.('');
    let pendingRoom = null;
    try {
      if (!joinDetails?.serverUrl || !joinDetails?.participantToken) {
        throw new Error('The meeting service did not return a LiveKit server URL and participant token. Please leave and join again.');
      }
      const room = new Room({
        adaptiveStream: true,
        dynacast: true,
        stopLocalTrackOnUnpublish: true,
        publishDefaults: { simulcast: true },
      });
      pendingRoom = room;
      roomRef.current = room;
      const addTrack = (track, participant, isLocal = false) => {
        if (!isCurrent()) return;
        const participantId = participant?.identity || 'local';
        const key = `${participantId}:${track.sid || track.mediaStreamTrack?.id || track.source}`;
        setTracks((current) => current.some((item) => item.track === track || item.key === key) ? current : [...current, { key, track, identity: participant?.name || participant?.identity || 'Participant', kind: track.kind, participantId, source: track.source, isLocal }]);
      };
      const removeTrack = (track) => {
        if (isCurrent()) setTracks((current) => current.filter((item) => item.track !== track));
      };
      const syncParticipants = () => { if (isCurrent()) setParticipantCount(room.remoteParticipants.size + 1); };
      room.on(RoomEvent.ParticipantConnected, syncParticipants);
      room.on(RoomEvent.ParticipantDisconnected, syncParticipants);
      room.on(RoomEvent.AudioPlaybackStatusChanged, () => { if (isCurrent()) setAudioBlocked(!room.canPlaybackAudio); });
      room.on(RoomEvent.LocalTrackUnpublished, (publication) => { if (isCurrent() && publication.source === 'screen_share') setScreenEnabled(false); });
      room.on(RoomEvent.TrackSubscribed, (track, publication, participant) => addTrack(track, participant));
      room.on(RoomEvent.LocalTrackPublished, (publication, participant) => { if (publication.track) addTrack(publication.track, participant, true); });
      room.on(RoomEvent.LocalTrackUnpublished, (publication, participant) => { if (publication.track) removeTrack(publication.track, participant); });
      room.on(RoomEvent.TrackUnsubscribed, (track, publication, participant) => removeTrack(track, participant));
      room.on(RoomEvent.ParticipantDisconnected, (participant) => { if (isCurrent()) setTracks((current) => current.filter((item) => item.participantId !== participant.identity)); });
      room.on(RoomEvent.ParticipantConnected, (participant) => {
        for (const publication of participant.trackPublications.values()) {
          if (publication.track) addTrack(publication.track, participant);
        }
      });
      room.on(RoomEvent.Reconnecting, () => {
        if (isCurrent()) { setMediaState('connecting'); setMessage('Connection interrupted. Reconnecting to the meeting…'); }
      });
      room.on(RoomEvent.Reconnected, () => {
        if (isCurrent()) { setMediaState('connected'); setMessage('You are back in the live meeting.'); }
      });
      room.on(RoomEvent.Disconnected, () => { if (isCurrent()) { setMediaState('disconnected'); setMessage('The media connection ended. You can reconnect while the meeting remains available.'); roomRef.current = null; setTracks([]); setMicEnabled(false); setCameraEnabled(false); setScreenEnabled(false); } });
      await room.connect(joinDetails.serverUrl, joinDetails.participantToken, { autoSubscribe: true });
      if (!isCurrent()) { await room.disconnect(); return; }
      syncParticipants();
      setAudioBlocked(!room.canPlaybackAudio);
      setMediaState('connected');
      setMessage('Connected to the live room. Enable your microphone or camera when ready.');
      const localParticipant = room.localParticipant;
      const existing = [...localParticipant.trackPublications.values()].map((publication) => publication.track).filter(Boolean);
      existing.forEach((track) => addTrack(track, localParticipant, true));
      room.remoteParticipants.forEach((participant) => {
        participant.trackPublications.forEach((publication) => {
          if (publication.track && publication.isSubscribed) addTrack(publication.track, participant);
        });
      });
    } catch (error) {
      if (pendingRoom) {
        if (roomRef.current === pendingRoom) roomRef.current = null;
        try { await pendingRoom.disconnect(); } catch { /* Connection setup may already have closed the room. */ }
      }
      if (isCurrent()) { setMediaState('error'); setMessage(error?.message || 'LiveKit connection failed. Check the network, camera/microphone permissions and meeting service credentials.'); }
      if (isCurrent()) onError?.(error?.message || 'LiveKit connection failed.');
    } finally { if (isCurrent()) { connectLock.current = false; setMediaBusy(false); } }
  }, [joinDetails, onError]);

  useEffect(() => {
    const token = joinDetails?.participantToken;
    if (!token || autoConnectToken.current === token) return;
    autoConnectToken.current = token;
    const timer = setTimeout(connect, 0);
    return () => { clearTimeout(timer); if (!roomRef.current && !connectLock.current) autoConnectToken.current = ''; };
  }, [joinDetails?.participantToken, connect]);

  const toggleMicrophone = async () => {
    const room = roomRef.current; if (!room || mediaBusy) return;
    setMediaBusy(true);
    try {
      const next = !micEnabled;
      await room.localParticipant.setMicrophoneEnabled(next);
      setMicEnabled(next);
      if (next) [...room.localParticipant.trackPublications.values()].map((p) => p.track).filter((t) => t?.kind === 'audio').forEach((track) => setTracks((current) => current.some((x) => x.track === track) ? current : [...current, { key: `local:${track.sid}`, track, identity: 'You', kind: 'audio', isLocal: true }]));
    } catch (error) { onError?.(error?.message || 'Microphone permission was not granted.'); }
    finally { setMediaBusy(false); }
  };
  const toggleCamera = async () => {
    const room = roomRef.current; if (!room || mediaBusy) return;
    setMediaBusy(true);
    try {
      const next = !cameraEnabled;
      await room.localParticipant.setCameraEnabled(next);
      setCameraEnabled(next);
      if (next) [...room.localParticipant.trackPublications.values()].map((p) => p.track).filter((t) => t?.kind === 'video').forEach((track) => setTracks((current) => current.some((x) => x.track === track) ? current : [...current, { key: `local:${track.sid}`, track, identity: 'You', kind: 'video', isLocal: true }]));
      else setTracks((current) => current.filter((x) => !(x.isLocal && x.kind === 'video' && x.track.source === 'camera')));
    } catch (error) { onError?.(error?.message || 'Camera permission was not granted.'); }
    finally { setMediaBusy(false); }
  };
  const toggleScreen = async () => {
    const room = roomRef.current; if (!room || mediaBusy) return;
    setMediaBusy(true);
    try { const next = !screenEnabled; await room.localParticipant.setScreenShareEnabled(next); setScreenEnabled(next); }
    catch (error) { onError?.(error?.message || 'Screen sharing is unavailable in this browser.'); }
    finally { setMediaBusy(false); }
  };
  const disconnect = async () => {
    generation.current += 1;
    connectLock.current = false;
    const room = roomRef.current; roomRef.current = null;
    if (room) { try { await room.disconnect(); } catch { /* The connection may already be closed. */ } }
    setTracks([]); setMicEnabled(false); setCameraEnabled(false); setScreenEnabled(false); setMediaState('disconnected');
    setMessage('You disconnected from media. The meeting itself remains active.');
  };

  return <div className={`lm-media-room lm-reference is-${mediaState}`}>
    <div className="lm-media-main">
      <div className="lm-media-stage">
        <div className="lm-stage-topbar"><span className="lm-stage-live"><i/> LIVE MEETING</span><span className="lm-stage-count">{mediaState === 'connected' ? `${participantCount} participant${participantCount === 1 ? '' : 's'}` : 'Media not connected'}</span></div>
        {tracks.some((item) => item.kind === 'video') ? <div className="lm-video-grid">{tracks.filter((item) => item.kind === 'video').map((item) => <div className="lm-video-tile" key={item.key}><video autoPlay playsInline muted={item.isLocal} ref={(node) => { if (node) trackElements.current.set(item.key, node); else trackElements.current.delete(item.key); }}/><span>{item.identity}{item.isLocal ? ' · You' : ''}</span></div>)}</div> : <div className="lm-media-orb" aria-hidden="true"><svg viewBox="0 0 48 48" width="42" height="42" fill="none" stroke="currentColor" strokeWidth="2.6" strokeLinecap="round">{mediaState==='error'?<><path d="M7 16a26 26 0 0 1 34 0M13 23a17 17 0 0 1 22 0M19 30a8 8 0 0 1 10 0M24 37h.01M7 40 41 6"/></>:<><circle cx="24" cy="24" r="4"/><path d="M15 14a14 14 0 0 0 0 20M33 14a14 14 0 0 1 0 20M9 8a23 23 0 0 0 0 32M39 8a23 23 0 0 1 0 32"/></>}</svg></div>}
        <span className={`lm-media-state lm-media-state--${mediaState}`}>{mediaState === 'connected' ? 'Connected securely' : mediaState === 'connecting' ? 'Connecting' : mediaState === 'error' ? 'Connection error' : mediaState === 'unavailable' ? 'Media unavailable' : 'Not connected'}</span>
        <h2>{mediaState === 'connected' ? 'You’re in the meeting' : mediaState === 'error' ? 'Unable to connect to meeting media' : 'Join the live conversation'}</h2><p>{message}</p>
        {mediaState !== 'connected' ? <div className="lm-connect-actions"><button className="lm-primary" type="button" onClick={async () => { if (onRenew && ['error','disconnected'].includes(mediaState)) { setMediaBusy(true); try { await onRenew(); } catch (error) { setMessage(error?.message || 'Could not renew media access.'); } finally { if (mounted.current) setMediaBusy(false); } } else connect(); }} disabled={mediaBusy || mediaState === 'connecting'}>{mediaBusy || mediaState === 'connecting' ? 'Connecting…' : mediaState === 'disconnected' ? 'Reconnect to meeting' : 'Try connection again'}</button><span>{mediaState === 'connecting' ? 'Establishing secure audio/video connection' : mediaState === 'error' ? 'Your invitation or room access was accepted. Check the media server’s secure WebSocket reachability, then retry.' : 'Preparing your meeting room'}</span></div> : <div className="lm-device-controls"><button type="button" className={micEnabled ? 'is-on' : ''} onClick={toggleMicrophone} disabled={mediaBusy}>{micEnabled ? 'Mute microphone' : 'Enable microphone'}</button><button type="button" className={cameraEnabled ? 'is-on' : ''} onClick={toggleCamera} disabled={mediaBusy}>{cameraEnabled ? 'Turn camera off' : 'Turn camera on'}</button><button type="button" className={screenEnabled ? 'is-on' : ''} onClick={toggleScreen} disabled={mediaBusy}>{screenEnabled ? 'Stop sharing' : 'Share screen'}</button><button type="button" className="is-danger" onClick={disconnect} disabled={mediaBusy}>Disconnect</button></div>}
      </div>
      {audioBlocked && mediaState === 'connected' && <button type="button" className="lm-secondary" onClick={async () => { try { await roomRef.current?.startAudio(); setAudioBlocked(false); } catch { setAudioBlocked(true); } }}>Enable meeting audio</button>}
      {tracks.some((item) => item.kind === 'audio') && <div className="lm-audio-tracks">{tracks.filter((item) => item.kind === 'audio').map((item) => <audio key={item.key} autoPlay playsInline muted={item.isLocal} ref={(node) => { if (node) trackElements.current.set(item.key, node); else trackElements.current.delete(item.key); }}/>)}</div>}
    </div>
    <div className="lm-session-details"><span>Meeting ID</span><code>{joinDetails.meetingId}</code><span>Participant</span><code>{joinDetails.participantIdentity || joinDetails.participantId}</code><span>Transcription consent</span><b>{joinDetails.transcriptionConsent === true ? 'Consented' : joinDetails.transcriptionConsent === false ? 'Declined' : 'Recorded by server'}</b><span>Media status</span><b className={`lm-session-status is-${mediaState}`}>{mediaState}</b></div>
    <div className="lm-room-footer"><p>Leaving or disconnecting does not end the meeting.</p><button type="button" className="lm-secondary" onClick={onLeave}>Close session panel</button></div>
  </div>;
}
