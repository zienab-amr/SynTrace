import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/settings/data/models/jira_sync_snapshot.dart';

void main() {
  test('reads backend historical sync states', () {
    const cases = {
      'NotStarted': JiraHistoricalSyncStatus.notStarted,
      'Running': JiraHistoricalSyncStatus.running,
      'Completed': JiraHistoricalSyncStatus.completed,
      'Failed': JiraHistoricalSyncStatus.failed,
    };
    for (final entry in cases.entries) {
      expect(
        JiraSyncSnapshot.fromJson({'syncStatus': entry.key}).syncStatus,
        entry.value,
      );
    }
  });

  test('webhook registration is independent and never invented', () {
    expect(
      JiraSyncSnapshot.fromJson({'webhookRegistered': true}).webhookRegistered,
      isTrue,
    );
    expect(
      JiraSyncSnapshot.fromJson({'webhookRegistered': false}).webhookRegistered,
      isFalse,
    );
    expect(JiraSyncSnapshot.fromJson({}).webhookRegistered, isNull);
    expect(
      JiraSyncSnapshot.fromJson({
        'webhookRegistered': 'true',
      }).webhookRegistered,
      isNull,
    );
  });

  test('unknown and missing states are not reported as completed', () {
    expect(
      JiraSyncSnapshot.fromJson({}).syncStatus,
      JiraHistoricalSyncStatus.unknown,
    );
    expect(
      JiraSyncSnapshot.fromJson({'syncStatus': 'FutureState'}).syncStatus,
      JiraHistoricalSyncStatus.unknown,
    );
  });

  test('historical sync completion does not imply AI publication', () {
    final snapshot = JiraSyncSnapshot.fromJson({'syncStatus': 'Completed'});
    expect(snapshot.aiImportPublishedAt, isNull);
  });

  test('parses server publication watermark and sync time separately', () {
    final snapshot = JiraSyncSnapshot.fromJson({
      'syncStatus': 'Completed',
      'lastSyncedAt': '2026-11-30T10:00:00Z',
      'aiImportPublishedAt': '2026-11-30T10:05:00Z',
    });
    expect(snapshot.lastSyncedAt, DateTime.utc(2026, 11, 30, 10));
    expect(snapshot.aiImportPublishedAt, DateTime.utc(2026, 11, 30, 10, 5));
  });

  test('explicit null publication does not reuse obsolete legacy value', () {
    final snapshot = JiraSyncSnapshot.fromJson({
      'aiImportPublishedAt': null,
      'aiImportCompletedAt': '2026-11-30T10:00:00Z',
    });
    expect(snapshot.aiImportPublishedAt, isNull);
  });

  test('legacy watermark supported without implying AI readiness', () {
    final snapshot = JiraSyncSnapshot.fromJson({
      'aiImportCompletedAt': '2026-11-30T10:00:00Z',
    });
    expect(snapshot.aiImportPublishedAt, DateTime.utc(2026, 11, 30, 10));
  });

  test('malformed timestamps remain unknown', () {
    final snapshot = JiraSyncSnapshot.fromJson({
      'lastSyncedAt': 17,
      'aiImportPublishedAt': 'invalid',
    });
    expect(snapshot.lastSyncedAt, isNull);
    expect(snapshot.aiImportPublishedAt, isNull);
  });
}
