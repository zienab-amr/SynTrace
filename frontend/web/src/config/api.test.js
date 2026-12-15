import { describe, expect, it, vi } from 'vitest';
import { isNgrokHostname } from './api.js';

describe('ngrok hostname detection', () => {
  it.each([
    'example.ngrok-free.dev',
    'example.ngrok-free.app',
    'example.ngrok.io',
    'example.ngrok.app',
  ])('recognizes %s', (hostname) => {
    expect(isNgrokHostname(hostname)).toBe(true);
  });

  it.each(['localhost', 'example.com', 'ngrok.example.com', '', null])('does not classify %s as ngrok', (hostname) => {
    expect(isNgrokHostname(hostname)).toBe(false);
  });
});

it('uses the browser hostname for same-origin ngrok deployments', async () => {
  vi.stubGlobal('location', { hostname: 'syntrace.ngrok-free.dev' });
  vi.stubEnv('VITE_API_URL', '');
  vi.resetModules();
  try {
    const { NEEDS_NGROK_HEADER } = await import('./api.js');
    expect(NEEDS_NGROK_HEADER).toBe(true);
  } finally {
    vi.unstubAllGlobals();
    vi.unstubAllEnvs();
    vi.resetModules();
  }
});
