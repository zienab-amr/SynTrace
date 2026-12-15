import { describe, expect, it } from 'vitest';
import { secureUuid } from './secureUuid.js';

describe('secureUuid', () => {
  it('generates an RFC 4122 UUID v4', () => {
    expect(secureUuid()).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i);
  });

  it('fails closed when secure randomness is unavailable', () => {
    expect(() => secureUuid({})).toThrow(/Secure randomness is unavailable/);
  });
});
