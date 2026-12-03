import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/projects/data/knowledge/project_knowledge_policy.dart';
import 'package:syntrace/features/projects/data/knowledge/project_knowledge_repository.dart';

void main() {
  const kind = KnowledgeSourceKind.documentation;
  const unlinked = KnowledgeSourceSummary(
    id: 'unlinked',
    clientId: 'c',
    kind: kind,
    title: 'Unassigned',
    version: 1,
    status: KnowledgeSourceStatus.awaitingReview,
  );
  const linked = KnowledgeSourceSummary(
    id: 'linked',
    clientId: 'c',
    projectId: 'p',
    kind: kind,
    title: 'Assigned',
    version: 1,
    status: KnowledgeSourceStatus.awaitingReview,
  );
  const other = KnowledgeSourceSummary(
    id: 'other',
    clientId: 'other',
    kind: kind,
    title: 'Other',
    version: 1,
    status: KnowledgeSourceStatus.awaitingReview,
  );
  final base = {'Clients.Read', 'Documentation.ReadPending'};
  test('client read and source read alone cannot open unlinked library', () {
    expect(
      ProjectKnowledgePolicy.canOpenLibrary(base.contains, false),
      isFalse,
    );
  });
  test(
    'explicit unlinked grant permits client library without Projects.Read',
    () {
      expect(
        ProjectKnowledgePolicy.canOpenLibrary(
          {...base, 'Clients.AccessUnlinkedKnowledge'}.contains,
          false,
        ),
        isTrue,
      );
    },
  );
  test(
    'company admin still needs explicit unlinked, client and source read grants',
    () {
      expect(
        ProjectKnowledgePolicy.canOpenLibrary(base.contains, true),
        isFalse,
      );
      expect(
        ProjectKnowledgePolicy.canOpenLibrary(
          {...base, 'Clients.AccessUnlinkedKnowledge'}.contains,
          true,
        ),
        isTrue,
      );
      expect(
        ProjectKnowledgePolicy.canOpenLibrary({'Clients.Read'}.contains, true),
        isFalse,
      );
      expect(
        ProjectKnowledgePolicy.canOpenLibrary(
          {'Documentation.ReadPending'}.contains,
          true,
        ),
        isFalse,
      );
    },
  );
  test('library rejects linked sources in detail scope', () {
    final grants = {...base, 'Clients.AccessUnlinkedKnowledge'};
    bool allowed(KnowledgeSourceSummary s) =>
        ProjectKnowledgePolicy.canReadSource(
          s,
          projectId: null,
          clientId: 'c',
          kind: kind,
          allows: grants.contains,
        );
    expect(allowed(unlinked), isTrue);
    expect(allowed(linked), isFalse);
    expect(allowed(other), isFalse);
  });
  test('mixed pages advance by raw count, including all-linked pages', () {
    KnowledgePage page(List<KnowledgeSourceSummary> items) =>
        KnowledgePage.fromItems(
          items,
          projectId: null,
          clientId: 'c',
          kind: kind,
          allowed: (_) => true,
        );
    expect(page([linked, unlinked]).items, [unlinked]);
    expect(page([linked, unlinked]).rawCount, 2);
    expect(page([linked]).items, isEmpty);
    expect(page([linked]).rawCount, 1);
  });
  test('foreign client or unauthorized visible records fail closed', () {
    expect(
      () => KnowledgePage.fromItems(
        [other],
        projectId: null,
        clientId: 'c',
        kind: kind,
        allowed: (_) => true,
      ),
      throwsFormatException,
    );
    expect(
      () => KnowledgePage.fromItems(
        [unlinked],
        projectId: null,
        clientId: 'c',
        kind: kind,
        allowed: (_) => false,
      ),
      throwsFormatException,
    );
  });
  test('link requires project read and publication authority', () {
    final grants = {
      ...base,
      'Clients.AccessUnlinkedKnowledge',
      'Projects.Read',
      'Documentation.Edit',
    };
    expect(ProjectKnowledgePolicy.canLink(unlinked, grants.contains), isFalse);
    grants.addAll(['Documentation.ReadApproved', 'Documentation.Approve']);
    expect(ProjectKnowledgePolicy.canLink(unlinked, grants.contains), isTrue);
    expect(ProjectKnowledgePolicy.canLink(linked, grants.contains), isFalse);
  });
}
