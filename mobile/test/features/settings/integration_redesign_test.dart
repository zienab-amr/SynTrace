import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/settings/data/models/integration_model.dart';
import 'package:syntrace/features/settings/data/models/github_model.dart';
import 'package:syntrace/features/settings/presentation/widgets/integration_card.dart';
import 'package:syntrace/features/projects/presentation/widgets/github/github_sync_status_badge.dart';
import 'package:syntrace/shared/widgets/design_system/app_status_badge.dart';

void main() {
  const connection = IntegrationModel(
    type: IntegrationType.github,
    name: 'GitHub',
    description: 'Connect your GitHub account',
    status: IntegrationStatus.connected,
    accountName: 'example-account',
  );

  Widget page(
    IntegrationModel integration, {
    VoidCallback? onDisconnect,
    bool dark = false,
    double scale = 1,
  }) => MaterialApp(
    theme: dark ? ThemeData.dark() : ThemeData.light(),
    home: Scaffold(
      body: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              IntegrationCard(
                integration: integration,
                onDisconnect: onDisconnect,
              ),
            ],
          ),
        ),
      ),
    ),
  );

  testWidgets('Narrow large text connection card fits in dark mode', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(page(connection, dark: true, scale: 1.8));
    expect(find.text('GitHub'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Saved connection is neutral and cannot disconnect', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      page(connection.copyWith(isFromCache: true), onDisconnect: () => calls++),
    );
    expect(find.text('Connected · Saved'), findsOneWidget);
    expect(
      tester.widget<AppStatusBadge>(find.byType(AppStatusBadge)).tone,
      AppStatusTone.neutral,
    );
    expect(find.text('Disconnect'), findsNothing);
    expect(calls, 0);
  });

  testWidgets('Verified connection preserves disconnect callback', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(page(connection, onDisconnect: () => calls++));
    await tester.tap(find.text('Disconnect'));
    expect(calls, 1);
  });

  testWidgets('Unknown connection does not expose disconnect', (tester) async {
    await tester.pumpWidget(
      page(
        connection.copyWith(status: IntegrationStatus.unknown),
        onDisconnect: () {},
      ),
    );
    expect(find.text('Not verified'), findsOneWidget);
    expect(find.text('Disconnect'), findsNothing);
  });

  testWidgets('All GitHub synchronization statuses retain server labels', (
    tester,
  ) async {
    for (final status in GitHubSyncStatus.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: GitHubSyncStatusBadge(status: status)),
        ),
      );
      expect(find.text(status.label), findsOneWidget);
      final badge = tester.widget<AppStatusBadge>(find.byType(AppStatusBadge));
      expect(
        badge.tone == AppStatusTone.success,
        status == GitHubSyncStatus.synced,
      );
      expect(tester.takeException(), isNull);
    }
  });
}
