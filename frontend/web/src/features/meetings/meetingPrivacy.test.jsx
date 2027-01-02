// @vitest-environment jsdom
import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import MeetingsCenter from './MeetingsCenter.jsx';
import { checkedConsent, checkedJoin } from './meetingIdentity.js';
import * as api from './meetingRoomService.js';

vi.mock('../../realtime/RealtimeProvider.jsx', () => ({ useProjectStatusEvent: () => {} }));
vi.mock('../../realtime/projectStatusRealtimeClient.js', () => ({ watchMeeting: vi.fn(), unwatchMeeting: vi.fn() }));
vi.mock('../../components/Workspace/MeetingAI.jsx', () => ({ default: () => null }));
vi.mock('./MeetingRoomPanel.jsx', () => ({ default: ({ joinDetails }) => <span>MEDIA-{joinDetails.meetingId}</span> }));
vi.mock('./meetingRoomService.js', () => ({
  getMeetingRoom: async id => ({ id, status: 'active' }),
  listMeetingParticipants: vi.fn(), removeMeetingParticipant: vi.fn(),
  getMeetingCapabilities: vi.fn(), getMeetingFinalization: async id => ({ meetingId: id }),
  listMeetingRooms: async () => ({ items: ['a', 'b'].map(id => ({ id, title:id, status:'active' })) }),
  getMeetingTranscript: async () => ({ items: [{ id: '1', sequenceNumber: 1, text: 'private text' }], nextAfter: 1, hasMore: false }),
  joinMeetingRoom: vi.fn(),
}));

let root, el;
beforeEach(async () => {
  vi.stubGlobal('IS_REACT_ACT_ENVIRONMENT', true);
  api.listMeetingParticipants.mockResolvedValue({ items: [{ id: 'user', displayName: 'Taylor' }] });
  api.removeMeetingParticipant.mockImplementation(async () => { api.listMeetingParticipants.mockResolvedValue({ items: [] }); });
  api.getMeetingCapabilities.mockResolvedValue({ canReadTranscript: true, canJoin: true });
  el = document.createElement('div');
  document.body.append(el);
  root = createRoot(el);
  await act(async () => root.render(<MeetingsCenter projects={[{ id: 'project' }]}/>));
});
afterEach(async () => {
  await act(async () => root.unmount());
  el.remove();
  vi.unstubAllGlobals();
  vi.useRealTimers();
});
const click = (text, index = 0) => act(async () => {
  [...el.querySelectorAll('button')].filter(b => b.textContent.includes(text))[index].click();
});
it('does not install a late join from the previous room', async () => {
  let finish;
  api.joinMeetingRoom.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
  await click('Open room');
  await act(async () => el.querySelector('input[value=yes]').click());
  await click('Join meeting');
  await click('Back to meetings');
  await click('Open room', 1);
  await act(async () => finish({ meetingId: 'a', participantId: 'guest' }));
  expect(el.textContent).not.toContain('MEDIA-a');
  expect(el.textContent).toContain('Join meeting');
});
it('clears an idle transcript after withdrawal without a realtime event', async () => {
  vi.useFakeTimers();
  await click('Open room');
  expect(el.textContent).toContain('private text');
  api.getMeetingCapabilities.mockResolvedValue({});
  await act(async () => vi.advanceTimersByTimeAsync(20000));
  expect(el.textContent).not.toContain('private text');
});
it('validates identity and the explicit choice including false', () => {
  expect(checkedConsent({data:{ParticipantId:'g', TranscriptionConsent:false}}, 'g', false)).toBe(false);
  expect(() => checkedConsent({participantId:'other', transcriptionConsent:false}, 'g', false)).toThrow();
  expect(() => checkedConsent({participantId:'g', transcriptionConsent:true}, 'g', false)).toThrow();
  expect(() => checkedJoin('a', {meetingId:'b',participantId:'g'})).toThrow();
});

it('removes a participant only after a successful host action', async () => {
  api.getMeetingCapabilities.mockResolvedValue({ isHost: true, canManageParticipants: true });
  await click('Open room');
  expect(el.textContent).toContain('Taylor');
  await click('Remove');
  expect(api.removeMeetingParticipant).toHaveBeenCalledWith('a', 'user');
  expect(el.textContent).not.toContain('Taylor');
});
