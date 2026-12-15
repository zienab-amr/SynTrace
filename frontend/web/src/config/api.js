// API requests target the domain root (/api), independently of the React mount path (/web).
// VITE_API_URL is an origin only. A mistakenly pasted Scalar URL (/scalar/v1#...) or /api suffix
// is normalized back to the origin so endpoint paths remain /api/... exactly once.
function normalizeApiOrigin(value) {
  const configured = String(value ?? '').trim(); // trims regular and non-breaking trailing spaces
  if (!configured) return '';

  let url;
  try {
    url = new URL(configured);
  } catch {
    throw new Error('VITE_API_URL must be an absolute backend origin, for example https://api.example.com.');
  }

  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password) {
    throw new Error('VITE_API_URL must use HTTP(S) and must not contain credentials.');
  }
  // Tokens travel in the Authorization header: a production build must never send them over plain HTTP.
  if (import.meta.env.PROD && url.protocol !== 'https:' && !['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) {
    throw new Error('VITE_API_URL must use HTTPS in production builds.');
  }

  if (url.pathname !== '/' || url.search || url.hash) {
    console.warn('VITE_API_URL should contain only the backend origin. The URL path, query and fragment were ignored.');
  }

  return url.origin;
}

export const API_BASE_URL = normalizeApiOrigin(import.meta.env.VITE_API_URL);

// Mocks are opt-in for isolated UI work only. Real backend is the default.
// import.meta.env.PROD is a build-time constant, so this is `false` and tree-shaken in production bundles.
export const USE_MOCK_AUTH = !import.meta.env.PROD && import.meta.env.VITE_USE_MOCK_AUTH === 'true';

// ngrok's browser interstitial header is only meaningful (and only allowed by CORS) for ngrok gateways.
// When VITE_API_URL is empty, API calls are same-origin, so inspect the browser hostname instead.
export function isNgrokHostname(hostname) {
  return /\.ngrok(-free)?\.(dev|app|io)$/i.test(String(hostname || '').trim().toLowerCase());
}

const apiHostname = API_BASE_URL ? new URL(API_BASE_URL).hostname : globalThis.location?.hostname;
export const NEEDS_NGROK_HEADER = isNgrokHostname(apiHostname);

export const ENDPOINTS = {
  login: '/api/Auth/login',
  refresh: '/api/Auth/refresh-token',
  logout: '/api/Auth/logout',
  sendOtp: '/api/Auth/send-otp',
  verifyOtp: '/api/Auth/verify-otp',
  register: '/api/Auth/register',
  resetPassword: '/api/Auth/reset-password',
  me: '/api/Employee/me',
  employees: '/api/Employee/all-employee',
  createEmployee: '/api/Employee/create-employee',
  roles: '/api/Role/get-all-roles',
  clients: '/api/Client',
  projects: '/api/projects',
  knowledgeSources: '/api/knowledge/sources',
  identitiesMe: '/api/integrations/identities/me',
  jiraEmployeeConnect: '/api/integrations/jira/connect-employee-jira?platform=react',
  jiraEmployeeDisconnect: '/api/integrations/jira/employee',
  githubEmployeeConnect: '/api/integrations/github/connect-employee?platform=react',
  githubEmployeeDisconnect: '/api/integrations/github/employee',
  jiraConnect: '/api/integrations/jira/connect-jira?platform=react',
  jiraPendingSites: '/api/integrations/Jira/pending-company-sites',
  jiraComplete: '/api/integrations/Jira/complete-company-connection',
  jiraSyncStatus: '/api/integrations/jira/sync/status',
  jiraSync: '/api/integrations/jira/sync?reregisterWebhook=false',
  githubConnect: '/api/integrations/github/connect?platform=react',
  githubAuthorizeCompany: '/api/integrations/github/authorize-company?platform=react',
  githubCompany: '/api/integrations/github/company',
  githubPending: (completionId) => `/api/integrations/github/pending?completionId=${encodeURIComponent(completionId)}`,
  githubComplete: '/api/integrations/github/complete',
  githubRepositories: '/api/integrations/github/repositories',
  githubProject: (projectId) => `/api/integrations/github/projects/${encodeURIComponent(projectId)}`,
  githubProjectRepository: (projectId) => `/api/integrations/github/projects/${encodeURIComponent(projectId)}/repository`,
  githubProjectSync: (projectId) => `/api/integrations/github/projects/${encodeURIComponent(projectId)}/sync`,
  assistantConversations: '/api/assistant/conversations',
  assistantAsk: '/api/assistant/ask',
  assistantMessages: (conversationId) => `/api/assistant/conversations/${encodeURIComponent(conversationId)}/messages`,
  assistantConversation: (conversationId) => `/api/assistant/conversations/${encodeURIComponent(conversationId)}`,
  knowledgeSource: (sourceId) => `/api/knowledge/sources/${encodeURIComponent(sourceId)}`,
  project: (projectId) => `/api/projects/${encodeURIComponent(projectId)}`,
  projectJira: (projectId) => `/api/projects/${encodeURIComponent(projectId)}/jira`,
};
