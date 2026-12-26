// Tolerant response readers shared by the feature services. The API may answer camelCase or PascalCase and may
// wrap payloads in { data | result | value }. These helpers normalize that in ONE place.
export const pick = (record, ...keys) => {
  for (const key of keys) {
    const value = record?.[key];
    if (value !== undefined && value !== null) return value;
  }
  return undefined;
};

export function unwrap(payload) {
  let data = payload;
  for (let depth = 0; depth < 4 && data && typeof data === 'object' && !Array.isArray(data); depth += 1) {
    const nested = pick(data, 'data', 'Data', 'result', 'Result', 'value', 'Value');
    if (!nested || typeof nested !== 'object') break;
    data = nested;
  }
  return data;
}

export function listOf(payload, ...keys) {
  const data = unwrap(payload);
  if (Array.isArray(data)) return data;
  for (const key of [...keys, 'items', 'Items', 'results', 'Results']) {
    const value = data?.[key];
    if (Array.isArray(value)) return value;
  }
  return [];
}

export const str = (value, fallback = '') => (typeof value === 'string' ? value : value == null ? fallback : String(value));
export const bool = (value) => value === true || value === 'true' || value === 1;
export const num = (value, fallback = 0) => { const n = Number(value); return Number.isFinite(n) ? n : fallback; };

/** Only same-site relative paths survive; everything else is dropped (no open redirects from API data). */
export function safeInternalPath(value) {
  if (typeof value !== 'string' || !value.startsWith('/') || value.startsWith('//') || value.includes('\\')) return '';
  for (let i = 0; i < value.length; i += 1) { const code = value.charCodeAt(i); if (code < 32 || code === 127) return ''; } // no control characters
  return value;
}

/** External links from API data: https only, no credentials. Returns '' when unsafe. */
export function safeHttpsUrl(value) {
  try {
    const url = new URL(String(value));
    if (url.protocol !== 'https:' || url.username || url.password) return '';
    return url.href;
  } catch { return ''; }
}
