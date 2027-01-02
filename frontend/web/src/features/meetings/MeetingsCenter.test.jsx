import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import MeetingsCenter from './MeetingsCenter.jsx';

vi.mock('../../realtime/RealtimeProvider.jsx', () => ({ useProjectStatusEvent: () => {} }));
vi.mock('../../realtime/projectStatusRealtimeClient.js', () => ({ watchMeeting: vi.fn(), unwatchMeeting: vi.fn() }));
vi.mock('./MeetingRoomPanel.jsx', () => ({ default: ({ joinDetails, onLeave }) => <div data-testid="media">{joinDetails.displayName}<button onClick={onLeave}>Leave meeting</button></div> }));
vi.mock('../../components/Workspace/MeetingAI.jsx', () => ({ default: ({ initialSourceId }) => <div>Review source: {initialSourceId}</div> }));

const id = '12345678-1234-4234-8234-123456789000';
const project = { projectId: 'P1', projectName: 'Engineering' };
const json = (value, status = 200) => new Response(JSON.stringify(value), { status, headers: { 'content-type': 'application/json' } });

let container, root, fetchMock, status, records, failCreate, askAnswer, finalStatus, host, allowed, createIDs;
const room = () => ({ id, projectId: 'P1', title: 'Sprint planning', isHost: host, status });
const capabilities = () => ({
  isHost: host, canJoin: allowed && status === 'Active', canManageParticipants: host && status === 'Active',
  canManageInvitations: host && ['Created', 'Active'].includes(status),
  canUseCopilot: allowed && host && status === 'Active', canReadTranscript: allowed && host,
});
const findButton = (label) => [...container.querySelectorAll('button')].find(button => button.textContent.trim() === label);
const flush = async (fn = () => {}) => { await act(async () => { await fn(); }); };
const click = async (label) => {
  const button = findButton(label);
  expect(button, label).toBeDefined();
  expect(button.disabled, label).toBe(false);
  await flush(() => button.click());
};
const setInput = async (input, value) => flush(() => {
  Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, value);
  input.dispatchEvent(new Event('input', { bubbles: true }));
});
const called = (suffix, method) => fetchMock.mock.calls.filter(([url, options]) => new URL(url, 'http://local.test').pathname.endsWith(suffix) && (!method || options.method === method));

beforeEach(async () => {
  globalThis.IS_REACT_ACT_ENVIRONMENT = true;
  vi.useFakeTimers();
  status = 'Created'; host = true; allowed = true; records = []; failCreate = false; askAnswer = ''; finalStatus = 'Finalizing'; createIDs = [];
  fetchMock = vi.fn(async (address, options) => {
    const url = new URL(address, 'http://local.test');
    const path = url.pathname, method = options.method;
    if (path === '/api/meeting-rooms' && method === 'GET') return json({ items: [room()] });
    if (path === '/api/meeting-rooms' && method === 'POST') {
      createIDs.push(JSON.parse(options.body).requestId);
      if (failCreate) { failCreate = false; return json({ detail: 'Gateway timeout' }, 503); }
      return json(room(), 201);
    }
    if (path === '/api/meeting-rooms/' + id) return json(room());
    if (path.endsWith('/capabilities')) return json(capabilities());
    if (path.endsWith('/start')) { status = 'Active'; return json(room()); }
    if (path.endsWith('/end')) { status = 'Ended'; return json(room()); }
    if (path.endsWith('/join')) return json({ meetingId: id, participantId: 'participant', participantIdentity: 'employee-p', displayName: 'Martina', serverUrl: 'wss://media.example.test', participantToken: 'test-token', transcriptionConsent: JSON.parse(options.body).transcriptionConsent });
    if (path.endsWith('/leave')) return new Response(null, { status: 204 });
    if (path.endsWith('/participants') || path.endsWith('/invitations')) return json({ items: [] });
    if (path.endsWith('/transcript')) {
      const cursor = Number(url.searchParams.get('after'));
      const rows = records.filter(row => row.sequenceNumber > cursor);
      const page = rows.slice(0, 100);
      return json({ items: page, nextAfter: page.at(-1)?.sequenceNumber || cursor, hasMore: rows.length > page.length });
    }
    if (path.endsWith('/copilot')) return json({ meetingId: id, meetingStatus: status, isBusy: false, transcriptSequence: records.length, analyzedSequence: records.length, evidenceScopeId: 'scope-1', suggestions: [] });
    if (path.endsWith('/copilot/ask')) { askAnswer = JSON.parse(options.body).question; return json({ evidenceScopeId: 'scope-1', suggestions: [], answer: { text: 'The team agreed to test the call.' } }); }
    if (path.endsWith('/finalization')) return json({ meetingId: id, meetingStatus: status, processingStatus: finalStatus, analysisSourceId: finalStatus === 'Completed' ? 'analysis-1' : null, isBusy: false });
    return json({ detail: 'Unexpected route ' + path }, 404);
  });
  vi.stubGlobal('fetch', fetchMock);
  container = document.createElement('div'); document.body.append(container);
  root = createRoot(container);
  await flush(() => root.render(<MeetingsCenter projects={[project]}/>));
});
afterEach(async () => {
  await flush(() => root.unmount());
  container.remove();
  vi.useRealTimers(); vi.unstubAllGlobals();
  delete globalThis.IS_REACT_ACT_ENVIRONMENT;
});

describe('live meeting UI against backend-shaped HTTP responses (no media provider)', () => {
  it('updates join capability after start without a realtime event, then joins with explicit consent and leaves', async () => {
    await click('Open room');
    expect(findButton('Join meeting').disabled).toBe(true);
    await click('Start meeting');
    await flush(() => container.querySelector('input[value="yes"]').click());
    await click('Join meeting');
    expect(container.querySelector('[data-testid="media"]').textContent).toContain('Martina');
    expect(JSON.parse(called('/join', 'POST').at(-1)[1].body)).toEqual({ transcriptionConsent: true });
    await click('Leave meeting');
    expect(container.querySelector('[data-testid="media"]')).toBeNull();
    expect(called('/leave', 'POST')).toHaveLength(1);
    expect(called('/end', 'POST')).toHaveLength(0);
  });

  it('polls lifecycle, drains transcript pages, submits a question once and opens the finalized analysis', async () => {
    await click('Open room');
    status = 'Active';
    records = Array.from({ length: 123 }, (_, index) => ({ id: 'line-' + (index + 1), sequenceNumber: index + 1, displayName: 'Martina', text: 'Segment ' + (index + 1) }));
    await flush(() => vi.advanceTimersByTimeAsync(5000));
    expect(container.textContent).toContain('Segment 123');
    expect(called('/transcript', 'GET').some(([url]) => url.includes('after=100'))).toBe(true);
    await setInput(container.querySelector('input[placeholder="Ask about this meeting…"]'), 'What did we agree?');
    await click('Ask');
    expect(askAnswer).toBe('What did we agree?');
    expect(called('/copilot/ask', 'POST')).toHaveLength(1);
    expect(container.textContent).toContain('The team agreed to test the call.');
    await click('End meeting');
    expect(container.textContent).toContain('Finalizing');
    finalStatus = 'Completed';
    await flush(() => vi.advanceTimersByTimeAsync(5000));
    await click('Open meeting review');
    expect(container.textContent).toContain('Review source: analysis-1');
  });

  it('never requests protected transcript, copilot or host participant APIs as a non-host', async () => {
    host = false; status = 'Active';
    await click('Open room');
    expect(called('/transcript', 'GET')).toHaveLength(0);
    expect(called('/copilot', 'GET')).toHaveLength(0);
    expect(called('/participants', 'GET')).toHaveLength(0);
    expect(container.textContent).not.toContain('Meeting Copilot');
  });

  it('reuses the request ID when retrying meeting creation', async () => {
    failCreate = true;
    await setInput(container.querySelector('input[placeholder="e.g. Sprint planning"]'), 'Sprint planning');
    await click('+ Create meeting');
    expect(container.textContent).toContain('Gateway timeout');
    await click('+ Create meeting');
    expect(createIDs).toHaveLength(2);
    expect(createIDs[0]).toBe(createIDs[1]);
  });

  it('removes media and sensitive data when the backend revokes access', async () => {
    status = 'Active';
    records = [{ id: 'one', sequenceNumber: 1, text: 'Confidential discussion' }];
    await click('Open room');
    await flush(() => container.querySelector('input[value="no"]').click());
    await click('Join meeting');
    expect(container.textContent).toContain('Confidential discussion');
    allowed = false;
    await flush(() => vi.advanceTimersByTimeAsync(5000));
    expect(container.querySelector('[data-testid="media"]')).toBeNull();
    expect(container.textContent).not.toContain('Confidential discussion');
    expect(container.textContent).not.toContain('Meeting Copilot');
  });
});
