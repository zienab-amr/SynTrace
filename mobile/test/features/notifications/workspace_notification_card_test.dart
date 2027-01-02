import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/notifications/data/notification_repository.dart';
import 'package:syntrace/features/notifications/presentation/widgets/workspace_notification_card.dart';

void main() {
  const notification = WorkspaceNotification(
    id: '1',
    eventType: 'assistant.completed',
    title: 'Assistant answer ready',
    description: 'Your workspace answer is available.',
    source: 'Internal',
    isRead: false,
  );
  for (final brightness in Brightness.values) {
    testWidgets('Notification actions at large text in $brightness', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(320, 650));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var toggles = 0;
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 650),
              textScaler: TextScaler.linear(1.5),
            ),
            child: Scaffold(
              body: ListView(
                children: [
                  WorkspaceNotificationCard(
                    notification: notification,
                    onToggleRead: () => toggles++,
                    onOpenHistory: () => opened++,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('Unread'), findsOneWidget);
      expect(find.text('Assistant answer ready'), findsOneWidget);
      await tester.tap(find.byTooltip('Mark read'));
      await tester.ensureVisible(find.text('Open assistant history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open assistant history'));
      expect(toggles, 1);
      expect(opened, 1);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('History action not exposed without callback', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: WorkspaceNotificationCard(notification: notification),
        ),
      ),
    );
    expect(find.text('Open assistant history'), findsNothing);
    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNull,
    );
  });
  testWidgets('Read access notification retains refresh action', (
    tester,
  ) async {
    var refreshed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WorkspaceNotificationCard(
            notification: const WorkspaceNotification(
              id: '2',
              eventType: 'authorization.roles.changed',
              title: 'Access updated',
              description: 'Review access',
              source: 'Internal',
              isRead: true,
            ),
            onRefreshAccess: () => refreshed++,
          ),
        ),
      ),
    );
    expect(find.text('Unread'), findsNothing);
    expect(find.byTooltip('Mark unread'), findsOneWidget);
    await tester.tap(find.text('Refresh access'));
    expect(refreshed, 1);
  });
}
