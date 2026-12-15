// Jira Write Agent (JW-10) contract. Base: /api/integrations/jira/write
// Sub-paths are kept in ONE table so aligning with JiraWriteAuthorizationController.cs is a one-file change.
// Verify against the controller before release (docs/API-INTEGRATION-CHECKLIST.md lists this as "assumed").
export const JW_BASE = '/api/integrations/jira/write';
const id = encodeURIComponent;
export const JW = Object.freeze({
  previews: `${JW_BASE}/previews`,
  preview: (previewId) => `${JW_BASE}/previews/${id(previewId)}`,
  revisePreview: (previewId) => `${JW_BASE}/previews/${id(previewId)}/revise`,
  confirmPreview: (previewId) => `${JW_BASE}/previews/${id(previewId)}/confirm`,
  prepareExecution: (previewId) => `${JW_BASE}/previews/${id(previewId)}/execution/prepare`,
  stageExecution: (executionId) => `${JW_BASE}/executions/${id(executionId)}/stage`,
  execution: (executionId) => `${JW_BASE}/executions/${id(executionId)}`,
  executeStep: (executionId, stepIndex) => `${JW_BASE}/executions/${id(executionId)}/steps/${id(stepIndex)}/execute`,
  recoverStep: (executionId, stepIndex) => `${JW_BASE}/executions/${id(executionId)}/steps/${id(stepIndex)}/recover`,
  ledger: `${JW_BASE}/executions`,
});

// Execution is OFF unless explicitly enabled at build time AND the backend reports dispatch approved.
export const JIRA_WRITE_EXECUTION_ENABLED = import.meta.env.VITE_JIRA_WRITE_EXECUTION_ENABLED === 'true';

export const OPERATION_TYPES = Object.freeze(['create', 'edit', 'assign', 'comment', 'transition', 'delete', 'bulk']);
