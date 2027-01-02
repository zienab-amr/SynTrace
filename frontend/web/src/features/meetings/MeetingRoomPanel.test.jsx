import { act, StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import MeetingRoomPanel, { isTranscriptionWorker } from './MeetingRoomPanel.jsx';

// A controllable stand-in for the SDK, so the tests measure media UI lifecycle
// without claiming to establish a WebRTC connection to a real SFU.
const sdk = vi.hoisted(() => ({ rooms: [], rejectConnect: false }));
vi.mock('livekit-client', () => {
  const names = ['ParticipantConnected','ParticipantDisconnected','ParticipantNameChanged','TrackSubscribed','TrackUnsubscribed','TrackPublished','TrackUnpublished','LocalTrackPublished','LocalTrackUnpublished','TrackMuted','TrackUnmuted','AudioPlaybackStatusChanged','Reconnecting','Reconnected','Disconnected'];
  const RoomEvent = Object.fromEntries(names.map(name => [name, name]));
  class Room {
    constructor() {
      this.events = new Map(); this.remoteParticipants = new Map(); this.canPlaybackAudio = false;
      const p = { identity: 'local', name: 'Martina', trackPublications: new Map(), isMicrophoneEnabled: false, isCameraEnabled: false, isScreenShareEnabled: false };
      p.setMicrophoneEnabled = vi.fn(async value => {p.isMicrophoneEnabled = value; this.emit('TrackMuted');});
      p.setCameraEnabled = vi.fn(async value => {p.isCameraEnabled = value; this.emit('TrackMuted');});
      p.setScreenShareEnabled = vi.fn(async value => {p.isScreenShareEnabled = value; this.emit('LocalTrackPublished');});
      this.localParticipant = p;
      this.connect = vi.fn(async () => { if (sdk.rejectConnect) throw new Error('connection failed'); });
      this.disconnect = vi.fn(async () => this.emit('Disconnected'));
      this.dispose = vi.fn(async () => { await this.disconnect(true); this.removeAllListeners(); });
      this.startAudio = vi.fn(async () => { this.canPlaybackAudio = true; this.emit('AudioPlaybackStatusChanged'); });
      sdk.rooms.push(this);
    }
    on(name, handler) { const set = this.events.get(name) || new Set(); set.add(handler); this.events.set(name, set); return this; }
    emit(name) { this.events.get(name)?.forEach(handler => handler()); }
    removeAllListeners() { this.events.clear(); }
  }
  return { Room, RoomEvent, Track: { Source: { Camera: 'camera', ScreenShare: 'screen_share' }, Kind: { Audio: 'audio' } } };
});
let root, container, onRenew, onError;
const joinDetails = { meetingId: 'meeting', participantToken: 'token', serverUrl: 'wss://media.example.test', displayName: 'Martina', transcriptionConsent: true };
const flush = async (fn = () => {}) => { await act(async () => { await fn(); }); };
const button = (label) => [...container.querySelectorAll('button')].find(el => (el.getAttribute('aria-label') || el.textContent) === label);
const render = async () => {
  await flush(() => root.render(<StrictMode><MeetingRoomPanel joinDetails={joinDetails} onError={onError} onRenew={onRenew} onLeave={vi.fn()}/></StrictMode>));
  await flush(() => vi.advanceTimersByTimeAsync(1));
};
beforeEach(() => {
  globalThis.IS_REACT_ACT_ENVIRONMENT = true; vi.useFakeTimers(); sdk.rooms = []; sdk.rejectConnect = false;
  onRenew = vi.fn(async () => {}); onError = vi.fn();
  container = document.createElement('div'); document.body.append(container); root = createRoot(container);
});
afterEach(async () => {
  await flush(() => root.unmount()); container.remove(); vi.useRealTimers();
  delete globalThis.IS_REACT_ACT_ENVIRONMENT;
});
describe('LiveKit adapter lifecycle, using a mocked SDK', () => {
  it('connects once in StrictMode, displays real SDK roster, attaches remote tracks and enables audio', async () => {
    await render();
    expect(sdk.rooms).toHaveLength(1);
    const room = sdk.rooms[0];
    expect(room.connect).toHaveBeenCalledWith(joinDetails.serverUrl, joinDetails.participantToken, { autoSubscribe: true });
    expect(container.textContent).toContain('Connected securely');
    const track = { attach: vi.fn(), detach: vi.fn() };
    const audio = { attach: vi.fn(), detach: vi.fn() };
    const p = { identity:'guest-1', name:'Guest', isMicrophoneEnabled:true, trackPublications: new Map([
      ['video', { trackSid:'video', track, kind:'video', source:'camera', isMuted:false, isSubscribed:true }],
      ['audio', { trackSid:'audio', track:audio, kind:'audio', source:'microphone', isMuted:false, isSubscribed:true }],
    ]) };
    await flush(() => { room.remoteParticipants.set('guest-1', p); room.emit('TrackSubscribed'); });
    expect(container.textContent).toContain('2 connected participants');
    expect(track.attach).toHaveBeenCalledWith(container.querySelector('video'));
    expect(audio.attach).toHaveBeenCalledWith(container.querySelector('audio'));
    await flush(() => button('Enable meeting audio').click());
    expect(room.startAudio).toHaveBeenCalledOnce();
    await flush(() => button('Enable microphone').click());
    expect(room.localParticipant.setMicrophoneEnabled).toHaveBeenCalledWith(true);
    expect(button('Mute microphone')).toBeDefined();
    await flush(() => button('Turn camera on').click());
    expect(room.localParticipant.setCameraEnabled).toHaveBeenCalledWith(true);
    await flush(() => button('Share screen').click());
    expect(room.localParticipant.setScreenShareEnabled).toHaveBeenCalledWith(true);
    await flush(() => { p.trackPublications.get('video').isMuted = true; room.emit('TrackMuted'); });
    expect(container.querySelector('video')).toBeNull();
    expect(track.detach.mock.calls.length).toBe(track.attach.mock.calls.length);
    await flush(() => { room.remoteParticipants.delete('guest-1'); room.emit('ParticipantDisconnected'); });
    expect(container.textContent).toContain('1 connected participant');
    expect(audio.detach.mock.calls.length).toBe(audio.attach.mock.calls.length);
    await flush(() => button('Disconnect media').click());
    expect(room.disconnect).toHaveBeenCalledWith(true);
    expect(container.textContent).not.toContain('Connected securely');
    await flush(() => button('Reconnect to meeting').click());
    expect(onRenew).toHaveBeenCalledOnce();
  });
  it('never shows a successful meeting when the SDK rejects the connection', async () => {
    sdk.rejectConnect = true;
    await render();
    expect(container.textContent).toContain('Connection error');
    expect(container.textContent).not.toContain('Connected securely');
    expect(onError).toHaveBeenCalledWith(expect.stringContaining('connection failed'));
    await flush(() => button('Reconnect to meeting').click());
    expect(onRenew).toHaveBeenCalledOnce();
  });
});

it('recognizes only the backend reserved transcription identity for the current meeting', () => {
  const id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  expect(isTranscriptionWorker('transcription-aaaaaaaaaaaa4aaa8aaaaaaaaaaaaaaa', id)).toBe(true);
  expect(isTranscriptionWorker('Transcription', id)).toBe(false);
  expect(isTranscriptionWorker('transcription-bbbbbbbbbbbb4bbb8bbbbbbbbbbbbbbb', id)).toBe(false);
});
