import { describe, expect, it } from 'vitest';
import { createSseParser } from './sse.js';
import { interpretStreamEvent } from '../services/chatService.js';

describe('SSE parser', () => {
  it('parses events split across chunks, comments and CRLF', () => {
    const parser = createSseParser();
    expect(parser.push('event: delta\r\ndata: {"te')).toEqual([]);
    const events = parser.push('xt":"hi"}\r\n\r\n: keep-alive\n\nevent: done\ndata: {}\n\n');
    expect(events).toEqual([{ name: 'delta', data: '{"text":"hi"}', id: '' }, { name: 'done', data: '{}', id: '' }]);
  });
  it('joins multi-line data', () => {
    const parser = createSseParser();
    expect(parser.push('data: a\ndata: b\n\n')[0].data).toBe('a\nb');
  });
});

describe('interpretStreamEvent', () => {
  it('maps gateway event names to one vocabulary', () => {
    expect(interpretStreamEvent({ name: 'delta', json: { text: 'x' } })).toEqual({ type: 'delta', text: 'x' });
    expect(interpretStreamEvent({ name: 'accepted', json: { conversationId: 'c', messageId: 'm' } })).toMatchObject({ type: 'accepted', conversationId: 'c', messageId: 'm' });
    expect(interpretStreamEvent({ name: 'cancelled', json: {} }).type).toBe('cancelled');
    expect(interpretStreamEvent({ name: 'error', json: { message: 'bad' } })).toMatchObject({ type: 'error', message: 'bad' });
    expect(interpretStreamEvent({ name: 'weird', json: {} }).type).toBe('ignored');
  });
});
