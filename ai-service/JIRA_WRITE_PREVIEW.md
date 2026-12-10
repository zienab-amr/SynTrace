# Jira write previews and meeting draft review

These internal endpoints use the existing AI internal API key. The public backend owns identity, write permissions, confirmation and all Jira mutations.

## Preview from chat

Forward an explicit Jira-writing request to `POST /internal/jira/preview`. Build this request on the server from the signed-in user, selected Jira site and current grants. Bind each stored preview to the employee, company, site, project and authorization revision. Keep site selection in the backend. Ticket keys alone do not identify a Jira site.

```json
{
  "companyId": "lab",
  "employeeId": "reviewer",
  "instruction": "Add a comment on IS-1 saying Ready for review",
  "featureAuthorization": {
    "contractVersion": 1,
    "authorizationRevision": "revision-from-backend",
    "effectivePermissions": ["Assistant.Use", "Jira.Read"],
    "sourceScopes": {"jiraProjectKeys": ["IS"]}
  },
  "writeScope": {
    "projectKey": "IS",
    "operations": ["comment"],
    "targets": {"IS-1": ["comment"]}
  }
}
```

The server supplies allowed operations for this request. Existing issues need an explicit per-issue operation grant in `targets`. Create needs project-level create permission. Supply only issues the user selected or referenced and can act on. Never derive these permissions from instructions or browser input.

A successful response contains `status: preview`, `projectKey` and `actions`. A clarification contains `status: clarification` and `question`. For a revision, supply the user's new instruction and `previous: {"actions": [...]}` from the stored preview after rechecking ownership and current scope. An out-of-scope action returns 403. Invalid or unavailable model output returns 503. No action has executed at this point.

| Operation | Preview fields |
| --- | --- |
| create | summary, optional workType, description, acceptance (strings), subtasks (titles) |
| edit | issueKey and at least one of summary and description |
| assign | issueKey, assignee (text to resolve against currently assignable accounts) |
| comment | issueKey, body |
| transition | issueKey, status (resolve against available transitions on that issue) |
| delete | issueKey |

A preview holds up to 20 actions including new subtasks. Before confirmation resolve Jira metadata, required fields, identities and transitions, and show the actual changes to the user. For bulk or destructive operations show the exact target list and obtain explicit confirmation. Submit the stored revision by ID, recheck permissions for the actual Jira actor, and return per-action outcomes. Confirmation and execution endpoints belong to the backend.

## Review a meeting draft after meeting approval

Forward a reviewer-authorized request to `POST /meetings/{sourceId}/drafts/{draftId}/review`. The backend supplies `companyId`, `allowedProjects`, and `reviewerId` from its authenticated context.

```json
{
  "companyId": "lab",
  "allowedProjects": ["IS"],
  "reviewerId": "reviewer",
  "expectedRevision": 0,
  "action": "save",
  "title": "Add a login screen",
  "acceptance": ["A user can sign in"],
  "subtasks": [{"title": "Implement UI"}]
}
```

Allowed actions are `save` and `approve`. Optional editable fields are title, description, acceptance and subtasks. Omitted fields retain their values. Supply empty lists to clear a list. The response is the usual meeting view with the draft's new `revision`. Old drafts start at revision zero. Approval can include final edits. Only a current pending draft under an approved meeting and approved item can be reviewed here. A missing or out-of-scope draft returns 404. A stale revision or invalid review state returns 409. Reload the preview before retrying a conflict.

Publication remains a separate backend action. Persist publication progress per draft and per subtask. If Jira may have accepted a request before a timeout, reconcile with Jira before resending. Test double submission, a delayed webhook, partial child failure, worker restart, permission revocation, and an ambiguous remote outcome.
