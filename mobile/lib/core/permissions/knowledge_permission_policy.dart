import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';

/// Client-side checks are only a visibility/interaction boundary. The API
/// authorizes the persisted source kind, version and project membership.
class KnowledgePermissionPolicy {
  KnowledgePermissionPolicy._();

  static String? module(KnowledgeSourceKind kind) => switch (kind) {
    KnowledgeSourceKind.meetingNotes => 'Meetings',
    KnowledgeSourceKind.documentation => 'Documentation',
    KnowledgeSourceKind.requirements => 'Requirements',
    KnowledgeSourceKind.unknown => null,
  };

  static bool has(
    KnowledgeSourceKind kind,
    String action,
    bool Function(String) allows,
  ) {
    final name = module(kind);
    return name != null && allows('$name.$action');
  }

  static bool canReadKind(
    KnowledgeSourceKind kind,
    bool Function(String) allows,
  ) => has(kind, 'ReadPending', allows) || has(kind, 'ReadApproved', allows);

  static bool canAccessUnlinked(
    bool Function(String) allows,
    bool isCompanyAdmin,
  ) => isCompanyAdmin || allows('Clients.AccessUnlinkedKnowledge');

  static bool canCreate(
    KnowledgeSourceKind kind,
    bool Function(String) allows, {
    required bool unlinked,
    required bool isCompanyAdmin,
  }) =>
      has(kind, 'Create', allows) &&
      has(kind, 'ReadPending', allows) &&
      (!unlinked || canAccessUnlinked(allows, isCompanyAdmin));

  static bool canReadSource(
    KnowledgeSourceSummary source,
    bool Function(String) allows, {
    required bool isCompanyAdmin,
  }) =>
      (source.projectId != null || canAccessUnlinked(allows, isCompanyAdmin)) &&
      source.status != KnowledgeSourceStatus.unknown &&
      has(
        source.kind,
        source.isPublished ? 'ReadApproved' : 'ReadPending',
        allows,
      );

  static bool canRetry(
    KnowledgeSourceSummary source,
    bool Function(String) allows, {
    required bool isCompanyAdmin,
  }) =>
      source.canRetry &&
      canReadSource(source, allows, isCompanyAdmin: isCompanyAdmin) &&
      has(source.kind, 'Edit', allows);

  // A missing publishedVersion can mean the server concealed it. Require
  // approved-read and approval conservatively for withdrawal in this UI.
  static bool canDelete(
    KnowledgeSourceSummary source,
    bool Function(String) allows, {
    required bool isCompanyAdmin,
  }) =>
      canReadSource(source, allows, isCompanyAdmin: isCompanyAdmin) &&
      has(source.kind, 'Delete', allows) &&
      has(source.kind, 'ReadPending', allows) &&
      has(source.kind, 'ReadApproved', allows) &&
      has(source.kind, 'Approve', allows);
}
