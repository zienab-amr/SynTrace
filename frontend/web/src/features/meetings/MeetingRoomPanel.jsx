import { useEffect, useRef, useState } from 'react';
import './live-meetings.css';

export default function MeetingRoomPanel({ joinDetails, onLeave, onError }) {
  const [mediaState, setMediaState] = useState('pending');
  const [message, setMessage] = useState('Your meeting access is ready. Connect your devices when you are ready.');
  const [tracks, setTracks] = useState([]);
  const [micEnabled, setMicEnabled] = useState(false);
  const [cameraEnabled, setCameraEnabled] = useState(false);
  const [screenEnabled, setScreenEnabled] = useState(false);
  const [mediaBusy, setMediaBusy] = useState(false);
  const roomRef = useRef(null);
  const mounted = useRef(true);
  const trackElements = useRef(new Map());

  useEffect(() => {
    mounted.current = true;
    return () => {
    mounted.current = false;
    const room = roomRef.current;
    roomRef.current = null;
    if (room) room.disconnect().catch(() => {});
    };
  }, []);

  useEffect(() => {
    tracks.forEach((entry) => {
      const element = trackElements.current.get(entry.key);
      if (element && entry.track) {
        try { entry.track.attach(element); } catch { /* A track can be detached during a room transition. */ }
      }
    });
    return () => tracks.forEach((entry) => {
      const element = trackElements.current.get(entry.key);
      if (element && entry.track) { try { entry.track.detach(element); } catch { /* Already detached. */ } }
    });
  }, [tracks]);

  const connect = async () => {
    if (mediaBusy || roomRef.current) return;
    setMediaBusy(true); setMediaState('connecting');
    const moduleUrl = import.meta.env.VITE_LIVEKIT_CLIENT_MODULE_URL;
    if (!moduleUrl) {
      setMediaState('unavailable');
      setMessage('The LiveKit browser SDK module is not configured. Set VITE_LIVEKIT_CLIENT_MODULE_URL to an approved ESM build after adding the official livekit-client dependency to the project.');
      setMediaBusy(false);
      return;
    }
    try {
      const sdk = await import(/* @vite-ignore */ moduleUrl);
      if (!sdk.Room || !sdk.createLocalTracks) throw new Error('The configured LiveKit module must export Room and createLocalTracks.');
      const room = new sdk.Room({ adaptiveStream: true, dynacast: true, stopLocalTrackOnUnpublish: true });
      const addTrack = (track, participant, isLocal = false) => {
        const key = `${participant?.identity || 'local'}:${track.sid || track.mediaStreamTrack?.id || Math.random()}`;
        setTracks((current) => current.some((item) => item.key === key) ? current : [...current, { key, track, identity: participant?.name || participant?.identity || 'Participant', kind: track.kind, isLocal }]);
      };
      const removeTrack = (track, participant) => {
        setTracks((current) => current.filter((item) => !(item.track === track && item.identity === (participant?.name || participant?.identity || 'Participant'))));
      };
      room.on(sdk.RoomEvent.TrackSubscribed, (track, publication, participant) => addTrack(track, participant));
      room.on(sdk.RoomEvent.LocalTrackPublished, (publication, participant) => { if (publication.track) addTrack(publication.track, participant, true); });
      room.on(sdk.RoomEvent.LocalTrackUnpublished, (publication, participant) => { if (publication.track) removeTrack(publication.track, participant); });
      room.on(sdk.RoomEvent.TrackUnsubscribed, (track, publication, participant) => removeTrack(track, participant));
      room.on(sdk.RoomEvent.ParticipantDisconnected, (participant) => setTracks((current) => current.filter((item) => item.identity !== (participant?.name || participant?.identity))));
      room.on(sdk.RoomEvent.Disconnected, () => { if (mounted.current) { setMediaState('disconnected'); setMessage('The media connection ended. You can reconnect while the meeting remains available.'); roomRef.current = null; setTracks([]); } });
      await room.connect(joinDetails.serverUrl, joinDetails.participantToken);
      if (!mounted.current) { await room.disconnect(); return; }
      roomRef.current = room;
      setMediaState('connected');
      setMessage('Connected to the live room. Enable your microphone or camera when ready.');
      const localParticipant = room.localParticipant;
      const existing = [...localParticipant.trackPublications.values()].map((publication) => publication.track).filter(Boolean);
      existing.forEach((track) => addTrack(track, localParticipant, true));
    } catch (error) {
      if (mounted.current) { setMediaState('error'); setMessage(error?.message || 'LiveKit connection failed. Check the SDK module and media server.'); }
      onError?.(error?.message || 'LiveKit connection failed.');
    } finally { if (mounted.current) setMediaBusy(false); }
  };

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
      else setTracks((current) => current.filter((x) => !(x.isLocal && x.kind === 'video')));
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
    const room = roomRef.current; roomRef.current = null;
    if (room) { try { await room.disconnect(); } catch { /* The connection may already be closed. */ } }
    setTracks([]); setMicEnabled(false); setCameraEnabled(false); setScreenEnabled(false); setMediaState('disconnected');
    setMessage('You disconnected from media. The meeting itself remains active.');
  };

  return <div className="lm-media-room">
    <div className="lm-media-main">
      <div className="lm-media-stage">
        {tracks.some((item) => item.kind === 'video') ? <div className="lm-video-grid">{tracks.filter((item) => item.kind === 'video').map((item) => <div className="lm-video-tile" key={item.key}><video autoPlay playsInline muted={item.isLocal} ref={(node) => { if (node) trackElements.current.set(item.key, node); else trackElements.current.delete(item.key); }}/><span>{item.identity}{item.isLocal ? ' · You' : ''}</span></div>)}</div> : <div className="lm-media-orb">◉</div>}
        <span className={`lm-media-state lm-media-state--${mediaState}`}>{mediaState === 'connected' ? 'Connected to LiveKit' : mediaState === 'connecting' ? 'Connecting' : mediaState === 'error' ? 'Connection error' : 'Media not connected'}</span>
        <h2>{joinDetails.displayName || 'You'} are in the meeting</h2><p>{message}</p>
        {mediaState !== 'connected' ? <button className="lm-primary" type="button" onClick={connect} disabled={mediaBusy}>{mediaBusy ? 'Connecting…' : mediaState === 'disconnected' ? 'Reconnect media' : 'Connect media'}</button> : <div className="lm-device-controls"><button type="button" className={micEnabled ? 'is-on' : ''} onClick={toggleMicrophone} disabled={mediaBusy}>{micEnabled ? 'Mute microphone' : 'Enable microphone'}</button><button type="button" className={cameraEnabled ? 'is-on' : ''} onClick={toggleCamera} disabled={mediaBusy}>{cameraEnabled ? 'Turn camera off' : 'Turn camera on'}</button><button type="button" className={screenEnabled ? 'is-on' : ''} onClick={toggleScreen} disabled={mediaBusy}>{screenEnabled ? 'Stop sharing' : 'Share screen'}</button><button type="button" className="is-danger" onClick={disconnect} disabled={mediaBusy}>Disconnect</button></div>}
      </div>
      {tracks.some((item) => item.kind === 'audio') && <div className="lm-audio-tracks">{tracks.filter((item) => item.kind === 'audio').map((item) => <audio key={item.key} autoPlay ref={(node) => { if (node) trackElements.current.set(item.key, node); else trackElements.current.delete(item.key); }}/>)}</div>}
    </div>
    <div className="lm-session-details"><span>Meeting ID</span><code>{joinDetails.meetingId}</code><span>Participant</span><code>{joinDetails.participantIdentity || joinDetails.participantId}</code><span>Transcription consent</span><b>{joinDetails.transcriptionConsent === true ? 'Consented' : joinDetails.transcriptionConsent === false ? 'Declined' : 'Recorded by server'}</b><span>Media status</span><b>{mediaState}</b></div>
    <div className="lm-room-footer"><p>Leaving or disconnecting does not end the meeting.</p><button type="button" className="lm-secondary" onClick={onLeave}>Close session panel</button></div>
  </div>;
}
