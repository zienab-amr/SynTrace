// Minimal, spec-compliant Server-Sent-Events parser for fetch() streams (EventSource cannot send an
// Authorization header). Pure functions so they can be unit-tested.

/** Incremental parser: feed text chunks, get back complete events. */
export function createSseParser() {
  let buffer = '';
  let event = { name: 'message', data: [], id: '' };
  const events = [];

  const dispatch = () => {
    if (event.data.length) events.push({ name: event.name, data: event.data.join('\n'), id: event.id });
    event = { name: 'message', data: [], id: '' };
  };

  return {
    push(chunk) {
      buffer += chunk;
      const lines = buffer.split(/\r\n|\n|\r/);
      buffer = lines.pop() ?? '';
      for (const line of lines) {
        if (line === '') { dispatch(); continue; }
        if (line.startsWith(':')) continue; // comment / keep-alive
        const index = line.indexOf(':');
        const field = index === -1 ? line : line.slice(0, index);
        const value = index === -1 ? '' : line.slice(index + 1).replace(/^ /, '');
        if (field === 'event') event.name = value || 'message';
        else if (field === 'data') event.data.push(value);
        else if (field === 'id') event.id = value;
      }
      return events.splice(0, events.length);
    },
    flush() { if (buffer) { this.push('\n'); } dispatch(); return events.splice(0, events.length); },
  };
}

/** Reads a streaming Response and calls onEvent({ name, data(raw string), json }) for every event. */
export async function readSseStream(response, onEvent, { signal } = {}) {
  if (!response.body) throw new Error('The server did not provide a readable stream.');
  const reader = response.body.getReader();
  const decoder = new TextDecoder('utf-8');
  const parser = createSseParser();
  const emit = (items) => items.forEach((item) => {
    let json = null;
    try { json = JSON.parse(item.data); } catch { /* plain-text payload */ }
    onEvent({ name: item.name, data: item.data, json, id: item.id });
  });
  try {
    for (;;) {
      if (signal?.aborted) throw signal.reason ?? new DOMException('Aborted', 'AbortError');
      const { value, done } = await reader.read();
      if (done) break;
      emit(parser.push(decoder.decode(value, { stream: true })));
    }
    emit(parser.push(decoder.decode()));
    emit(parser.flush());
  } finally { try { reader.releaseLock(); } catch { /* already released */ } }
}
