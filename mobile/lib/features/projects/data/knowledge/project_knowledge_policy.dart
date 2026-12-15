import 'package:syntrace/core/permissions/knowledge_permission_policy.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';

class ProjectKnowledgePolicy {
  ProjectKnowledgePolicy._();

  static bool supports(KnowledgeSourceKind kind) =>
      kind == KnowledgeSourceKind.documentation ||
      kind == KnowledgeSourceKind.requirements;

  static bool canRead(
    KnowledgeSourceKind kind,
    bool Function(String) allows, {
    bool unlinked = false,
    bool isCompanyAdmin = false,
  }) =>
      supports(kind) &&
      (unlinked
          ? allows('Clients.Read') &&
                KnowledgePermissionPolicy.canAccessUnlinked(
                  allows,
                  isCompanyAdmin,
                )
          : allows('Projects.Read')) &&
      KnowledgePermissionPolicy.canReadKind(kind, allows);

  static bool canCreate(
    KnowledgeSourceKind kind,
    bool Function(String) allows, {
    bool unlinked = false,
    bool isCompanyAdmin = false,
  }) =>
      canRead(
        kind,
        allows,
        unlinked: unlinked,
        isCompanyAdmin: isCompanyAdmin,
      ) &&
      KnowledgePermissionPolicy.has(kind, 'Create', allows) &&
      KnowledgePermissionPolicy.has(kind, 'ReadPending', allows);

  static bool canReadSource(
    KnowledgeSourceSummary source, {
    required String? projectId,
    required String clientId,
    required KnowledgeSourceKind kind,
    required bool Function(String) allows,
    bool isCompanyAdmin = false,
  }) =>
      source.projectId == projectId &&
      source.clientId == clientId &&
      source.kind == kind &&
      canRead(
        kind,
        allows,
        unlinked: projectId == null,
        isCompanyAdmin: isCompanyAdmin,
      ) &&
      source.status != KnowledgeSourceStatus.unknown &&
      KnowledgePermissionPolicy.has(
        kind,
        source.isPublished ? 'ReadApproved' : 'ReadPending',
        allows,
      );

  static bool canEdit(
    KnowledgeSourceSummary source,
    bool Function(String) allows, {
    bool isCompanyAdmin = false,
  }) =>
      canRead(
        source.kind,
        allows,
        unlinked: source.projectId == null,
        isCompanyAdmin: isCompanyAdmin,
      ) &&
      KnowledgePermissionPolicy.has(source.kind, 'Edit', allows) &&
      KnowledgePermissionPolicy.has(source.kind, 'ReadPending', allows) &&
      (!source.isPublished ||
          KnowledgePermissionPolicy.has(source.kind, 'ReadApproved', allows));

  static bool canReview(
    KnowledgeSourceSummary source,
    bool Function(String) allows, {
    bool isCompanyAdmin = false,
  }) =>
      canRead(
        source.kind,
        allows,
        unlinked: source.projectId == null,
        isCompanyAdmin: isCompanyAdmin,
      ) &&
      source.status == KnowledgeSourceStatus.awaitingReview &&
      KnowledgePermissionPolicy.has(source.kind, 'ReadPending', allows) &&
      KnowledgePermissionPolicy.has(source.kind, 'Approve', allows);

  static bool canWithdraw(
    KnowledgeSourceSummary source,
    bool Function(String) allows, {
    bool isCompanyAdmin = false,
  }) =>
      canRead(
        source.kind,
        allows,
        unlinked: source.projectId == null,
        isCompanyAdmin: isCompanyAdmin,
      ) &&
      KnowledgePermissionPolicy.canDelete(
        source,
        allows,
        isCompanyAdmin: isCompanyAdmin,
      );

  // Require authority to invalidate a previous publication, even if its pointer
  // is hidden. The server still checks the current source and target membership.
  static bool canLink(
    KnowledgeSourceSummary source,
    bool Function(String) allows, {
    bool isCompanyAdmin = false,
  }) =>
      source.projectId == null &&
      allows('Projects.Read') &&
      canEdit(source, allows, isCompanyAdmin: isCompanyAdmin) &&
      KnowledgePermissionPolicy.has(source.kind, 'ReadApproved', allows) &&
      KnowledgePermissionPolicy.has(source.kind, 'Approve', allows);

  static bool canOpenLibrary(
    bool Function(String) allows,
    bool isCompanyAdmin,
  ) =>
      [KnowledgeSourceKind.documentation, KnowledgeSourceKind.requirements].any(
        (kind) => canRead(
          kind,
          allows,
          unlinked: true,
          isCompanyAdmin: isCompanyAdmin,
        ),
      );

  static Map<String, dynamic> reviewBody(
    List<KnowledgeEvidenceModel> evidence,
    Map<String, bool> decisions, {
    required bool publish,
  }) {
    final ids = evidence.map((e) => e.id).toSet();
    if (ids.length != evidence.length ||
        evidence.length > 100 ||
        ids.length != decisions.length ||
        !ids.every(decisions.containsKey) ||
        (publish && !decisions.values.any((v) => v))) {
      throw const FormatException(
        'Review every item and approve at least one to publish.',
      );
    }
    return {
      'decisions': [
        for (final e in evidence) {'id': e.id, 'approve': decisions[e.id]!},
      ],
      'publish': publish,
    };
  }
}
