import { describe, expect, it } from 'vitest';
import { normalizeJoinResponse, normalizeMeetingRoom } from './meetingRoomService.js';

describe('meeting room response normalization', () => {
  it('normalizes camelCase and PascalCase room payloads', () => {
    expect(normalizeMeetingRoom({ Id: 'room-1', ProjectId: 'project-1', Title: 'Planning', Status: 'Started', IsHost: true })).toMatchObject({
      id: 'room-1', projectId: 'project-1', title: 'Planning', status: 'Started', isHost: true,
    });
  });

  it('accepts only secure LiveKit websocket URLs and a participant token', () => {
    expect(normalizeJoinResponse({ serverUrl: 'wss://media.example.test', participantToken: 'short-lived-token', meetingId: 'm1' })).toMatchObject({
      serverUrl: 'wss://media.example.test', participantToken: 'short-lived-token', meetingId: 'm1',
    });
    expect(() => normalizeJoinResponse({ serverUrl: 'http://media.example.test', participantToken: 'token' })).toThrow(/invalid media connection/i);
    expect(() => normalizeJoinResponse({ serverUrl: 'wss://media.example.test' })).toThrow(/invalid media connection/i);
  });
});
