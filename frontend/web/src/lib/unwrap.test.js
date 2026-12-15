import { describe, expect, it } from 'vitest';
import { safeHttpsUrl, safeInternalPath, listOf } from './unwrap.js';
import { classifyError } from './errors.js';
import { identityFromToken } from './jwt.js';

describe('url safety', () => {
  it('only allows clean https URLs', () => {
    expect(safeHttpsUrl('https://a.atlassian.net/browse/ERP-1')).toContain('ERP-1');
    for (const bad of ['http://a.com', 'javascript:alert(1)', 'data:text/html,x', 'https://u:p@a.com', '//a.com', '']) expect(safeHttpsUrl(bad)).toBe('');
  });
  it('only allows same-site relative paths', () => {
    expect(safeInternalPath('/app/assistant')).toBe('/app/assistant');
    for (const bad of ['//evil.com', 'https://evil.com', '/\\evil', '/a\nb', 'app']) expect(safeInternalPath(bad)).toBe('');
  });
});
describe('helpers', () => {
  it('reads wrapped lists', () => { expect(listOf({ data: { items: [1, 2] } })).toEqual([1, 2]); });
  it('classifies errors', () => {
    expect(classifyError({ status: 409 })).toBe('conflict');
    expect(classifyError({ status: 403 })).toBe('forbidden');
    expect(classifyError({ name: 'StaleSessionError' })).toBe('stale');
  });
  it('reads identity claims without trusting them', () => {
    const b64 = (o) => btoa(JSON.stringify(o)).replace(/=+$/, '').replace(/\+/g, '-').replace(/\//g, '_');
    const token = `${b64({ alg: 'none' })}.${b64({ sub: 'u1', companyId: 'c1', exp: 2000000000 })}.sig`;
    expect(identityFromToken(token)).toMatchObject({ subject: 'u1', company: 'c1' });
    expect(identityFromToken('garbage')).toBeNull();
  });
});
