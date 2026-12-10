import { describe, expect, it } from 'vitest';
import { vetAuthorizationUrl, isAllowedProviderUrl } from './oauth.js';

describe('OAuth URL allow-list', () => {
  it('accepts provider hosts over https', () => {
    expect(vetAuthorizationUrl({ url: 'https://github.com/login/oauth/authorize?x=1' }, 'GitHub')).toContain('github.com');
    expect(vetAuthorizationUrl('https://auth.atlassian.com/authorize?x=1', 'Jira')).toContain('atlassian.com');
  });
  it('blocks look-alike hosts, http, credentials and other providers', () => {
    for (const url of ['https://github.com.evil.io/x', 'http://github.com/x', 'https://user:pw@github.com/x', 'https://evilgithub.com/x', 'javascript:alert(1)']) {
      expect(isAllowedProviderUrl(url, 'github')).toBe(false);
    }
    expect(() => vetAuthorizationUrl({ url: 'https://auth.atlassian.com/x' }, 'GitHub')).toThrow();
    expect(() => vetAuthorizationUrl({}, 'GitHub')).toThrow();
  });
});
