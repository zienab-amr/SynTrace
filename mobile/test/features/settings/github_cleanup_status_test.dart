import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/settings/data/models/github_model.dart';

void main() {
  const source = GitHubSyncCoverage(
    bindingId: 'binding-1',
    repositoryId: 10,
    fullName: 'org/repo',
    requestedVersion: 1,
    completedVersion: 1,
    phase: 'complete',
  );

  GitHubProjectStatus project({
    String? binding = 'binding-1',
    String name = 'org/repo',
    String branch = 'main',
    GitHubSyncStatus sync = GitHubSyncStatus.synced,
    GitHubCleanupStatus? cleanup,
  }) => GitHubProjectStatus(
    projectId: 'project-1',
    bindingId: binding,
    repositoryId: binding == null ? null : 10,
    fullName: name,
    defaultBranch: branch,
    syncStatus: sync,
    cleanupStatus: cleanup,
  );

  test('company cleanup statuses round trip through the cache JSON', () {
    for (final status in GitHubCleanupStatus.values) {
      final parsed = GitHubCompanyStatus.fromJson({
        'connected': false,
        'cleanupStatus': status.value,
      });
      expect(parsed.cleanupStatus, status);
      expect(
        GitHubCompanyStatus.fromJson(parsed.toJson()).cleanupStatus,
        status,
      );
    }
  });

  test('missing, null and future cleanup values are safe', () {
    expect(
      GitHubCompanyStatus.fromJson({'connected': true}).cleanupStatus,
      isNull,
    );
    expect(GitHubCleanupStatus.fromJson(null), isNull);
    expect(
      GitHubCleanupStatus.fromJson('future_status'),
      GitHubCleanupStatus.unknown,
    );
  });

  test('project cleanup status round trips independently of sync', () {
    final original = project(cleanup: GitHubCleanupStatus.notificationPending);
    final parsed = GitHubProjectStatus.fromJson(original.toJson());
    expect(parsed.cleanupStatus, GitHubCleanupStatus.notificationPending);
    expect(parsed.syncStatus, GitHubSyncStatus.synced);
    expect(parsed.matchesActivitySource(source), isTrue);
  });

  test('publication is not confirmation of AI cleanup', () {
    expect(GitHubCleanupStatus.notificationPublished.isPending, isFalse);
    expect(
      GitHubCleanupStatus.notificationPublished.label,
      contains('not confirmed'),
    );
    expect(GitHubCleanupStatus.notificationPending.isPending, isTrue);
    expect(GitHubCleanupStatus.localCleanupPending.isPending, isTrue);
  });

  test('unmapped, revoked or unknown binding cannot expose old activity', () {
    expect(
      project(
        binding: null,
        sync: GitHubSyncStatus.notMapped,
      ).matchesActivitySource(source),
      isFalse,
    );
    expect(
      project(sync: GitHubSyncStatus.unavailable).matchesActivitySource(source),
      isFalse,
    );
    expect(
      project(sync: GitHubSyncStatus.unknown).matchesActivitySource(source),
      isFalse,
    );
    expect(
      project(binding: 'binding-2').matchesActivitySource(source),
      isFalse,
    );
  });

  test('rename, default branch and sync transitions invalidate a revision', () {
    final original = project();
    expect(project(name: 'org/renamed').matchesActivitySource(source), isFalse);
    expect(
      project(branch: 'develop').hasSameActivityRevision(original),
      isFalse,
    );
    expect(
      project(sync: GitHubSyncStatus.pending).hasSameActivityRevision(original),
      isFalse,
    );
    expect(
      project(
        sync: GitHubSyncStatus.retrying,
      ).hasSameActivityRevision(original),
      isFalse,
    );
    expect(project().hasSameActivityRevision(original), isTrue);
  });
}
