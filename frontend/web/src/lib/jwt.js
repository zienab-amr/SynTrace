// UI-only claim reader. The signature is NOT verified here (the API is the authority); the claims are used
// only to notice that the signed-in identity or organization changed so cached data can be dropped.
function base64UrlDecode(segment) {
  const padded = segment.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(segment.length / 4) * 4, '=');
  const binary = atob(padded);
  const bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0));
  return new TextDecoder().decode(bytes);
}

export function readJwtClaims(token) {
  if (typeof token !== 'string') return null;
  const parts = token.split('.');
  if (parts.length !== 3) return null;
  try {
    const claims = JSON.parse(base64UrlDecode(parts[1]));
    return claims && typeof claims === 'object' ? claims : null;
  } catch { return null; }
}

const CLAIM_ALIASES = {
  subject: ['sub', 'nameid', 'http://schemas.xmlsoap.org/ws/2005/05/identity/claims/nameidentifier'],
  company: ['companyId', 'company_id', 'cid', 'tenant', 'tid'],
  session: ['sid', 'jti', 'sessionId'],
};
const firstClaim = (claims, names) => names.map((name) => claims?.[name]).find((value) => value !== undefined && value !== null);

/** { subject, company, session, expiresAt } or null. Any field can be undefined. */
export function identityFromToken(token) {
  const claims = readJwtClaims(token);
  if (!claims) return null;
  return {
    subject: firstClaim(claims, CLAIM_ALIASES.subject),
    company: firstClaim(claims, CLAIM_ALIASES.company),
    session: firstClaim(claims, CLAIM_ALIASES.session),
    expiresAt: typeof claims.exp === 'number' ? claims.exp * 1000 : null,
  };
}

export function sameIdentity(a, b) {
  if (!a || !b) return false;
  return String(a.subject ?? '') === String(b.subject ?? '') && String(a.company ?? '') === String(b.company ?? '');
}
