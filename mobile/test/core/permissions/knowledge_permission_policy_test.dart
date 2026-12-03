import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/knowledge_permission_policy.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';

void main() {
  KnowledgeSourceSummary source({
    String? projectId = 'project',
    KnowledgeSourceStatus status = KnowledgeSourceStatus.awaitingReview,
    KnowledgeSourceKind kind = KnowledgeSourceKind.meetingNotes,
  }) => KnowledgeSourceSummary(
    id: 'source',
    clientId: 'client',
    projectId: projectId,
    kind: kind,
    title: 'Note',
    version: 1,
    status: status,
  );
  test('create requires the matching pending-read grant', () {
    final grants = {'Documentation.Create', 'Meetings.ReadPending'};
    expect(
      KnowledgePermissionPolicy.canCreate(
        KnowledgeSourceKind.documentation,
        grants.contains,
        unlinked: false,
        isCompanyAdmin: false,
      ),
      isFalse,
    );
    grants.add('Documentation.ReadPending');
    expect(
      KnowledgePermissionPolicy.canCreate(
        KnowledgeSourceKind.documentation,
        grants.contains,
        unlinked: false,
        isCompanyAdmin: false,
      ),
      isTrue,
    );
  });
  test('unlinked create requires explicit client grant even for admin', () {
    final grants = {'Meetings.Create', 'Meetings.ReadPending'};
    bool allowed(bool admin) => KnowledgePermissionPolicy.canCreate(
      KnowledgeSourceKind.meetingNotes,
      grants.contains,
      unlinked: true,
      isCompanyAdmin: admin,
    );
    expect(allowed(false), isFalse);
    expect(allowed(true), isFalse);
    grants.add('Clients.AccessUnlinkedKnowledge');
    expect(allowed(false), isTrue);
  });
  test('published and pending have distinct read grants', () {
    final grants = {'Meetings.ReadApproved'};
    expect(
      KnowledgePermissionPolicy.canReadSource(
        source(),
        grants.contains,
        isCompanyAdmin: false,
      ),
      isFalse,
    );
    expect(
      KnowledgePermissionPolicy.canReadSource(
        source(status: KnowledgeSourceStatus.published),
        grants.contains,
        isCompanyAdmin: false,
      ),
      isTrue,
    );
  });
  test('unlinked source and unknown source fail closed', () {
    final grants = {'Meetings.ReadPending'};
    expect(
      KnowledgePermissionPolicy.canReadSource(
        source(projectId: null),
        grants.contains,
        isCompanyAdmin: false,
      ),
      isFalse,
    );
    expect(
      KnowledgePermissionPolicy.canReadSource(
        source(kind: KnowledgeSourceKind.unknown),
        grants.contains,
        isCompanyAdmin: true,
      ),
      isFalse,
    );
  });
  test('retry requires edit and pending-read access', () {
    final grants = {'Meetings.ReadPending'};
    final failed = source(status: KnowledgeSourceStatus.extractionFailed);
    expect(
      KnowledgePermissionPolicy.canRetry(
        failed,
        grants.contains,
        isCompanyAdmin: false,
      ),
      isFalse,
    );
    grants.add('Meetings.Edit');
    expect(
      KnowledgePermissionPolicy.canRetry(
        failed,
        grants.contains,
        isCompanyAdmin: false,
      ),
      isTrue,
    );
  });
  test('withdrawal does not infer absence of hidden published version', () {
    final grants = {'Meetings.ReadPending', 'Meetings.Delete'};
    expect(
      KnowledgePermissionPolicy.canDelete(
        source(),
        grants.contains,
        isCompanyAdmin: false,
      ),
      isFalse,
    );
    grants.addAll({'Meetings.ReadApproved', 'Meetings.Approve'});
    expect(
      KnowledgePermissionPolicy.canDelete(
        source(),
        grants.contains,
        isCompanyAdmin: false,
      ),
      isTrue,
    );
  });
}
