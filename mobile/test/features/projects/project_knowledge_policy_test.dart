import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'package:syntrace/features/projects/data/knowledge/project_knowledge_policy.dart';

void main() {
  const doc = KnowledgeSourceKind.documentation;
  const req = KnowledgeSourceKind.requirements;
  const source = KnowledgeSourceSummary(
    id: 'source',
    clientId: 'client',
    projectId: 'project',
    kind: doc,
    title: 'Spec',
    version: 1,
    status: KnowledgeSourceStatus.awaitingReview,
  );
  const evidence = KnowledgeEvidenceModel(
    id: 'e1',
    kind: KnowledgeEvidenceKind.requirement,
    text: 'Test requirement',
    quote: 'Test requirement',
    quoteOffset: 0,
    decision: KnowledgeEvidenceDecision.pending,
  );
  test('requires both project and kind read permissions', () {
    expect(
      ProjectKnowledgePolicy.canRead(
        doc,
        {'Documentation.ReadPending'}.contains,
      ),
      isFalse,
    );
    expect(
      ProjectKnowledgePolicy.canRead(
        doc,
        {'Projects.Read', 'Documentation.ReadPending'}.contains,
      ),
      isTrue,
    );
    expect(
      ProjectKnowledgePolicy.canRead(
        req,
        {'Projects.Read', 'Documentation.ReadPending'}.contains,
      ),
      isFalse,
    );
  });
  test('create requires read pending and create permission', () {
    expect(
      ProjectKnowledgePolicy.canCreate(
        doc,
        {
          'Projects.Read',
          'Documentation.ReadApproved',
          'Documentation.Create',
        }.contains,
      ),
      isFalse,
    );
    expect(
      ProjectKnowledgePolicy.canCreate(
        doc,
        {
          'Projects.Read',
          'Documentation.ReadPending',
          'Documentation.Create',
        }.contains,
      ),
      isTrue,
    );
  });
  test('cross-project, cross-client and wrong-kind data rejected', () {
    final allows = {'Projects.Read', 'Documentation.ReadPending'}.contains;
    bool read(String p, String c, KnowledgeSourceKind k) =>
        ProjectKnowledgePolicy.canReadSource(
          source,
          projectId: p,
          clientId: c,
          kind: k,
          allows: allows,
        );
    expect(read('project', 'client', doc), isTrue);
    expect(read('other', 'client', doc), isFalse);
    expect(read('project', 'other', doc), isFalse);
    expect(read('project', 'client', req), isFalse);
  });
  test('review is separate from editing', () {
    final grants = {
      'Projects.Read',
      'Documentation.ReadPending',
      'Documentation.Approve',
    };
    expect(ProjectKnowledgePolicy.canReview(source, grants.contains), isTrue);
    expect(ProjectKnowledgePolicy.canEdit(source, grants.contains), isFalse);
  });
  test('withdraw requires conservative full publication authority', () {
    final grants = {
      'Projects.Read',
      'Documentation.ReadPending',
      'Documentation.Delete',
    };
    expect(
      ProjectKnowledgePolicy.canWithdraw(source, grants.contains),
      isFalse,
    );
    grants.addAll(['Documentation.ReadApproved', 'Documentation.Approve']);
    expect(ProjectKnowledgePolicy.canWithdraw(source, grants.contains), isTrue);
  });
  test(
    'publish requires explicit complete review with at least one approval',
    () {
      expect(
        () => ProjectKnowledgePolicy.reviewBody([evidence], {}, publish: true),
        throwsFormatException,
      );
      expect(
        () => ProjectKnowledgePolicy.reviewBody(
          [evidence],
          {'e1': false},
          publish: true,
        ),
        throwsFormatException,
      );
      expect(
        ProjectKnowledgePolicy.reviewBody(
          [evidence],
          {'e1': true},
          publish: true,
        ),
        {
          'decisions': [
            {'id': 'e1', 'approve': true},
          ],
          'publish': true,
        },
      );
    },
  );
  test('reject version sends explicit false decisions without publishing', () {
    expect(
      ProjectKnowledgePolicy.reviewBody(
        [evidence],
        {'e1': false},
        publish: false,
      ),
      {
        'decisions': [
          {'id': 'e1', 'approve': false},
        ],
        'publish': false,
      },
    );
  });
}
