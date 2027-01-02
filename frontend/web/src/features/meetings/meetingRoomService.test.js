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

describe('media URL and credential boundary', () => {
  it.each([
    'wss://user:password@media.example.test',
    'wss://media.example.test/?credential=unsafe',
    'wss://media.example.test/#fragment',
    'wss://',
  ])('rejects unexpected credential-bearing or malformed URL %s', (serverUrl) => {
    expect(() => normalizeJoinResponse({ serverUrl, participantToken: 'test' })).toThrow(/invalid media connection/i);
  });
  it('rejects a whitespace token and preserves the explicit false consent from the server', () => {
    expect(() => normalizeJoinResponse({ serverUrl: 'wss://media.example.test', participantToken: '   ' })).toThrow(/invalid media connection/i);
    expect(normalizeJoinResponse({ serverUrl: 'wss://media.example.test', participantToken: 'test', transcriptionConsent: false }).transcriptionConsent).toBe(false);
  });
});
