import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/notifications/data/notification_repository.dart';

void main() {
  test('personal event types are classified without granting permissions', () {
    WorkspaceNotification event(String type) => WorkspaceNotification.fromJson({
      'id': 'id',
      'eventType': type,
      'title': 'Title',
      'description': 'Description',
      'source': 'internal',
      'isRead': false,
    });
    expect(event('authorization.roles.changed').changesAccess, isTrue);
    expect(event('authorization.permissions.changed').changesAccess, isTrue);
    expect(event('assistant.completed').opensHistory, isTrue);
    expect(event('unknown').opensHistory, isFalse);
    expect(event('unknown').changesAccess, isFalse);
  });
  test('preferences preserve all three backend fields', () {
    final json = {
      'jiraEnabled': false,
      'gitHubEnabled': true,
      'internalEnabled': false,
    };
    expect(NotificationPreferences.fromJson(json).toJson(), json);
  });
  test('empty notification page preserves nullable next offset', () {
    final page = NotificationPage.fromJson({
      'items': [],
      'nextOffset': null,
      'unreadCount': 0,
    });
    expect(page.items, isEmpty);
    expect(page.nextOffset, isNull);
  });
}
