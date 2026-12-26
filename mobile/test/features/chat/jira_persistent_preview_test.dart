import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/jira_write/jira_persistent_preview.dart';

void main() {
  final now = DateTime.utc(2026, 12, 7, 20);

  Map<String, dynamic> payload({
    int revision = 1,
    String id = '12345678-1234-1234-1234-123456789012',
  }) => {
    'contractVersion': 1,
    'status': 'preview',
    'projectId': 'project-1',
    'projectKey': 'SYNT',
    'previewId': id,
    'revision': revision,
    'createdAtUtc': now.toIso8601String(),
    'expiresAtUtc': now.add(const Duration(minutes: 30)).toIso8601String(),
    'persisted': true,
    'executionEnabled': false,
    'actions': [
      {'operation': 'create', 'summary': 'Test preview'},
    ],
  };

  test('Parses persistent preview identity', () {
    final draft = JiraPersistentPreview.fromJson(payload());

    expect(draft.revision, 1);
    expect(draft.projectId, 'project-1');
    expect(draft.remainingAt(now).inMinutes, 30);
  });

  test('Expiration uses the server timestamp', () {
    final draft = JiraPersistentPreview.fromJson(payload());

    expect(draft.isExpiredAt(now.add(const Duration(minutes: 29))), isFalse);

    expect(draft.isExpiredAt(now.add(const Duration(minutes: 30))), isTrue);
  });

  test('Remaining time cannot become negative', () {
    final draft = JiraPersistentPreview.fromJson(payload());

    expect(draft.remainingAt(now.add(const Duration(hours: 1))), Duration.zero);
  });

  test('Accepts the next revision of the same preview', () {
    final draft = JiraPersistentPreview.fromJson(payload());

    final revised = draft.acceptRevision(payload(revision: 2));

    expect(revised.id, draft.id);
    expect(revised.revision, 2);
    expect(revised.expiresAtUtc, draft.expiresAtUtc);
  });

  test('Rejects a different preview identity', () {
    final draft = JiraPersistentPreview.fromJson(payload());

    expect(
      () => draft.acceptRevision(
        payload(revision: 2, id: '87654321-1234-1234-1234-123456789012'),
      ),
      throwsFormatException,
    );
  });

  test('Rejects a skipped revision', () {
    final draft = JiraPersistentPreview.fromJson(payload());

    expect(
      () => draft.acceptRevision(payload(revision: 3)),
      throwsFormatException,
    );
  });

  test('Rejects a revision above the server limit', () {
    expect(
      () => JiraPersistentPreview.fromJson(payload(revision: 21)),
      throwsFormatException,
    );
  });

  test('Rejects an execution-enabled response', () {
    final json = payload()..['executionEnabled'] = true;

    expect(() => JiraPersistentPreview.fromJson(json), throwsFormatException);
  });

  test('Rejects an unexpected expiration extension', () {
    final draft = JiraPersistentPreview.fromJson(payload());

    final json = payload(revision: 2)
      ..['expiresAtUtc'] = now.add(const Duration(hours: 1)).toIso8601String();

    expect(() => draft.acceptRevision(json), throwsFormatException);
  });
}
