import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/dashboard/data/models/dashboard_models.dart';
import 'package:syntrace/features/dashboard/data/models/dashboard_statistics.dart';
import 'package:syntrace/features/dashboard/presentation/widgets/dashboard_header.dart';
import 'package:syntrace/features/dashboard/presentation/widgets/web_dashboard_overview.dart';

void main() {
  final data = DashboardData(
    counts: DashboardCounts(
      clients: 2,
      knowledge: 0,
      statistics: DashboardStatistics.fromJson({
        'projects': {
          'state': 'available',
          'data': {
            'total': 1,
            'active': 0,
            'notStarted': 1,
            'onHold': 0,
            'completed': 0,
            'cancelled': 0,
            'archived': 0,
          },
        },
        'employees': {
          'state': 'available',
          'data': {'total': 1},
        },
        'clients': {
          'state': 'available',
          'data': {'total': 2},
        },
        'tasks': {
          'state': 'available',
          'data': {
            'total': 26,
            'bugs': 0,
            'overdue': 0,
            'byStatus': [
              {'key': 'To Do', 'count': 26},
            ],
          },
        },
        'myTasks': {
          'state': 'available',
          'data': {'total': 11},
        },
        'sprints': {
          'state': 'available',
          'data': {'total': 1},
        },
        'gitHub': {
          'state': 'available',
          'data': {'repositories': 1, 'commits': 189, 'pullRequests': 4},
        },
      }),
    ),
  );
  for (final brightness in Brightness.values) {
    for (final width in [320.0, 390.0, 768.0, 1440.0]) {
      testWidgets('Dashboard parity fits $width $brightness', (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    DashboardHeader(
                      name: 'Rodaina Mohamed Hashim',
                      allows: (_) => true,
                    ),
                    WebDashboardOverview(data: data, allows: (_) => true),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.text('Welcome back, Rodaina Mohamed Hashim'),
          findsOneWidget,
        );
        expect(find.text('GitHub repositories'), findsOneWidget);
        expect(find.text('Backend-reported count'), findsNothing);
        expect(find.text('189'), findsOneWidget);
        expect(find.text('To Do'), findsOneWidget);
      });
    }
  }
  testWidgets('unauthorized task and GitHub metrics never render counts', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WebDashboardOverview(data: data, allows: (_) => false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('189'), findsNothing);
    expect(find.text('GitHub repositories'), findsNothing);
    expect(find.text('My tasks'), findsNothing);
    expect(find.text('Integrations'), findsNothing);
    expect(find.text('26'), findsNothing);
    expect(find.text('To Do'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
