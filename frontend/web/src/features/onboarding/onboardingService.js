import { request } from '../../services/apiClient.js';
import { bool, num, pick, str, unwrap } from '../../lib/unwrap.js';

export function normalizeOnboarding(payload) {
  const data = unwrap(payload) || {};
  const steps = pick(data, 'steps', 'Steps') || {};
  return {
    companyId: str(pick(data, 'companyId', 'CompanyId')),
    organizationName: str(pick(data, 'organizationName', 'OrganizationName')),
    status: str(pick(data, 'status', 'Status')),
    isFinished: bool(pick(data, 'isFinished', 'IsFinished')),
    currentStep: num(pick(data, 'currentStep', 'CurrentStep')),
    totalSteps: num(pick(data, 'totalSteps', 'TotalSteps')),
    industry: str(pick(data, 'industry', 'Industry')),
    teamSize: str(pick(data, 'teamSize', 'TeamSize')),
    updatedAt: str(pick(data, 'updatedAt', 'UpdatedAt')),
    finishedAt: str(pick(data, 'finishedAt', 'FinishedAt')),
    revision: str(pick(data, 'revision', 'Revision')),
    readiness: {
      organizationRegistered: bool(pick(steps, 'organizationRegistered', 'OrganizationRegistered')),
      teamCreated: bool(pick(steps, 'teamCreated', 'TeamCreated')),
      projectCreated: bool(pick(steps, 'projectCreated', 'ProjectCreated')),
      jiraConnected: bool(pick(steps, 'jiraConnected', 'JiraConnected')),
      gitHubConnected: bool(pick(steps, 'gitHubConnected', 'GitHubConnected')),
    },
  };
}
export const getOnboarding = () => request('/api/onboarding', { retryOn401: false }).then(normalizeOnboarding);
export const saveOnboardingProgress = (body) => request('/api/onboarding/progress', { method: 'PUT', body, retryOn401: false }).then(normalizeOnboarding);
export const finishOnboarding = (body) => request('/api/onboarding/status', { method: 'PUT', body, retryOn401: false }).then(normalizeOnboarding);
