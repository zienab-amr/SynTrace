// OAuth start URLs come from the backend. Even so, the browser only navigates to an HTTPS URL on the provider's
// own host allow-list (defence against a tampered/compromised response or an open-redirect in the gateway).
const PROVIDER_HOSTS = {
  github: ['github.com'],
  jira: ['auth.atlassian.com', 'atlassian.com'],
};

export function findAuthorizationUrl(value, depth = 0) {
  if (depth > 5 || value == null) return '';
  if (typeof value === 'string') { const candidate = value.trim(); return /^https:\/\//i.test(candidate) ? candidate : ''; }
  if (Array.isArray(value) || typeof value !== 'object') return '';
  const keys = ['url', 'Url', 'authorizationUrl', 'AuthorizationUrl', 'authorizeUrl', 'AuthorizeUrl', 'authUrl', 'AuthUrl', 'authorization_url', 'authorize_url', 'redirectUrl', 'RedirectUrl'];
  for (const key of keys) { const found = findAuthorizationUrl(value[key], depth + 1); if (found) return found; }
  for (const key of ['data', 'Data', 'result', 'Result', 'payload', 'Payload', 'value', 'Value']) { const found = findAuthorizationUrl(value[key], depth + 1); if (found) return found; }
  return '';
}

export function isAllowedProviderUrl(url, provider) {
  try {
    const parsed = new URL(url);
    if (parsed.protocol !== 'https:' || parsed.username || parsed.password) return false;
    const hosts = PROVIDER_HOSTS[provider] || [];
    return hosts.some((host) => parsed.hostname === host || parsed.hostname.endsWith(`.${host}`));
  } catch { return false; }
}

/** Returns a vetted URL or throws. Never navigates to anything outside the provider allow-list. */
export function vetAuthorizationUrl(response, provider) {
  const url = findAuthorizationUrl(response);
  if (!url) throw new Error(`The backend did not return a valid ${provider} authorization URL.`);
  if (!isAllowedProviderUrl(url, provider.toLowerCase())) throw new Error(`The ${provider} authorization URL points to an unexpected host and was blocked.`);
  return url;
}
