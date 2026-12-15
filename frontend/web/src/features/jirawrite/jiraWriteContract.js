// Exact routes from JiraWriteAuthorizationController.cs.
export const JW_BASE = '/api/integrations/jira/write';
const id = encodeURIComponent;
export const JW = Object.freeze({
  preview: `${JW_BASE}/preview`,
  getPreview: (previewId) => `${JW_BASE}/preview/${id(previewId)}`,
  revisePreview: (previewId) => `${JW_BASE}/preview/${id(previewId)}/revise`,
  metadata: (previewId) => `${JW_BASE}/preview/${id(previewId)}/metadata`,
  confirmPreview: (previewId) => `${JW_BASE}/preview/${id(previewId)}/confirm`,
  prepareExecution: (previewId) => `${JW_BASE}/preview/${id(previewId)}/execution/prepare`,
  stageExecution: (previewId) => `${JW_BASE}/preview/${id(previewId)}/execution/stage`,
  execution: (previewId) => `${JW_BASE}/preview/${id(previewId)}/execution`,
  executeStep: (previewId, stepIndex) => `${JW_BASE}/preview/${id(previewId)}/execution/steps/${id(stepIndex)}/execute`,
  recoverStep: (previewId, stepIndex) => `${JW_BASE}/preview/${id(previewId)}/execution/steps/${id(stepIndex)}/recover`,
  discard: (previewId) => `${JW_BASE}/preview/${id(previewId)}/discard`,
  check: `${JW_BASE}/check`,
});

// Backend currently reports executionEnabled=false until durable dispatch security validation is complete.
// The server response remains authoritative; this flag can only disable, never enable, execution.
export const JIRA_WRITE_EXECUTION_ENABLED = false;
export const OPERATION_TYPES = Object.freeze(['create', 'edit', 'assign', 'comment', 'transition', 'delete']);
