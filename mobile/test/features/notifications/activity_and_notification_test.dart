import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/notifications/data/activity_repository.dart';
import 'package:syntrace/features/notifications/data/models/jira_event_model.dart';
import 'package:syntrace/features/notifications/data/notification_repository.dart';
import 'package:syntrace/features/notifications/presentation/cubit/jira_events_cubit.dart';
import 'package:syntrace/features/notifications/presentation/cubit/jira_events_state.dart';

class _Requests implements ActivityRepository {
  final pending = <Completer<ActivityPage?>>[];
  final offsets = <int>[];
  final tokens = <CancelToken>[];
  @override
  Future<ActivityPage?> list(String? source, int offset, CancelToken token) {
    offsets.add(offset);
    tokens.add(token);
    final call = Completer<ActivityPage?>();
    pending.add(call);
    return call.future;
  }
}

void main() {
  JiraEventModel event(String id) => JiraEventModel.fromJson({
    'id': id,
    'type': 'issue',
    'source': 'jira',
    'projectId': 'p',
    'projectName': 'P',
    'label': 'Updated',
    'atUtc': '2026-12-01T22:00:00Z',
  });
  test(
    'Filter cancels stale responses and repeated page IDs update in place',
    () async {
      final repo = _Requests();
      final feed = JiraEventsCubit(repository: repo);
      final old = feed.loadEvents();
      expect(feed.state, isA<JiraEventsLoading>());
      final latest = feed.filter('jira');
      expect(repo.tokens.first.isCancelled, isTrue);
      repo.pending.last.complete(ActivityPage([event('a')], 30, false));
      await latest;
      repo.pending.first.complete(ActivityPage([event('old')], null, false));
      await old;
      expect((feed.state as JiraEventsLoaded).events.single.id, 'a');
      final next = feed.loadEvents(more: true);
      expect(repo.offsets, [0, 0, 30]);
      repo.pending.last.complete(
        ActivityPage([event('a'), event('b')], null, false),
      );
      await next;
      expect((feed.state as JiraEventsLoaded).events.map((e) => e.id), [
        'a',
        'b',
      ]);
      await feed.close();
    },
  );
  test(
    'Missing endpoint, empty results, error and scope disposal remain distinct',
    () async {
      final repo = _Requests();
      final feed = JiraEventsCubit(repository: repo);
      var request = feed.loadEvents();
      repo.pending.last.complete(null);
      await request;
      expect(feed.state, isA<JiraEventsUnavailable>());
      request = feed.loadEvents();
      repo.pending.last.complete(const ActivityPage([], null, false));
      await request;
      expect((feed.state as JiraEventsLoaded).events, isEmpty);
      request = feed.loadEvents();
      repo.pending.last.completeError(StateError('sensitive'));
      await request;
      expect(
        (feed.state as JiraEventsError).message,
        isNot(contains('sensitive')),
      );
      request = feed.loadEvents();
      await feed.close();
      expect(repo.tokens.last.isCancelled, isTrue);
      repo.pending.last.complete(ActivityPage([event('late')], null, false));
      await request;
      expect(feed.state, isNot(isA<JiraEventsLoaded>()));
    },
  );
  test('Unknown sources and backwards offsets fail closed', () {
    expect(
      () => JiraEventModel.fromJson({'source': 'audit', 'type': 'issue'}),
      throwsFormatException,
    );
    expect(
      () => ActivityPage.fromJson({
        'items': [],
        'nextOffset': 0,
        'limited': false,
      }, 30),
      throwsFormatException,
    );
  });
  test('Same wording does not collapse different notification IDs', () {
    WorkspaceNotification n(String id, bool read) =>
        WorkspaceNotification.fromJson({
          'id': id,
          'source': 'internal',
          'title': '',
          'eventType': 'authorization.roles.changed',
          'isRead': read,
          'createdAtUtc': '2026-12-15T13:20:00',
        });
    final items = mergeNotifications([
      n('a', false),
      n('b', false),
      n('a', true),
    ]);
    expect(items.length, 2);
    expect(items.first.isRead, isTrue);
    expect(items.last.isRead, isFalse);
    expect(items.first.createdAtUtc!.isUtc, isTrue);
    expect(items.first.title, 'Workspace update');
    expect(items.first.changesAccess, isTrue);
  });
}
