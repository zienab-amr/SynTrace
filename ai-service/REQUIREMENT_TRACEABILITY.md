# Requirement traceability in Neo4j

The backend owns confirmations, dispositions and reviewer decisions. Jarvis can already read approved requirement evidence through the knowledge worker. The other records below describe the Neo4j projection for the future SQL synchronization contract. The graph gateway v1 exposes only its existing node and edge types.

## Identity and relationships

| Graph record | Link and version semantics |
| --- | --- |
| TraceRequirement | One per tenant and backend requirement ID. Identical text never joins two requirements. |
| TraceRequirementVersion | The active KnowledgeEvidence node also carries this label when the published evidence supplies a requirement ID. Its source ID, source version and evidence ID identify the approval. The stable requirement links to it via HAS_VERSION. Replacement and withdrawal remove the active evidence through the existing knowledge-worker transaction. SQL owns the version history. |
| RequirementGitHubLink | Join a specific requirement version to one entity via the backend link ID. Keep binding ID, repository ID, entity kind, entity ID, confirmed GitHub source version and current GitHub source version. Use the backend state and active binding at read time. Activity readers may see commits and PRs; files require code permission. |
| RequirementTestCase | Belongs to the exact requirement ID, evidence ID and source version. Each RequirementTestExecution belongs to a case and keeps its execution ID, sequence, outcome and evidence type. Use the latest sequence within that case for current reported status. Keep earlier executions as history. |
| RequirementDefectLink | Relates a requirement version to a scoped Jira bug. Optionally points to the specific failed execution and case identified by SQL. Preserve defect state, link state, latest test outcome and retest state independently. A closed issue can still have a pending or failed retest. |
| RequirementImpactItem | Identifies a review candidate for a specific evidence version. Its target scope disambiguates Jira connections, GitHub bindings and requirement test cases. Preserve the backend reason: requirementRevisionChanged, githubRevisionChanged, bothRevisionsChanged or confirmationPairChanged. Restricted or partial responses describe only visible coverage. |
| RequirementDeliveryDecision | Preserve decision ID, evidence ID, source version, reviewer, sequence and attested evidence fingerprint when supplied by the authoritative source. Display acceptedByReviewer only for the current backend assessment. The verification type manualReviewerAttestation carries no production deployment claim. |

## Synchronization boundary

The public backend DTOs describe employee-scoped views. A partial page or a restricted result cannot be used to delete global graph records or establish global absence. Before enabling a writer, the internal contract must identify authoritative records, tenant and project ownership, version ordering, removals/revocations and how a reader verifies synchronization freshness. Until then Jarvis can describe visible Jira or GitHub activity and the evidence needed for confirmation. It cannot report SQL review outcomes through this projection.
