import 'dart:typed_data';
import 'package:syntrace/features/notifications/presentation/screens/notification_center_screen.dart';

import 'package:syntrace/features/dashboard/presentation/widgets/web_dashboard_overview.dart';
import 'package:syntrace/features/projects/presentation/widgets/projects_filters.dart';

import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/features/audit/data/audit_entry.dart';
import 'package:syntrace/features/notifications/data/notification_repository.dart';
import 'package:syntrace/features/notifications/presentation/widgets/workspace_notification_card.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';
import 'package:syntrace/shared/widgets/layouts/project_workflow_screen.dart';
import 'package:syntrace/shared/widgets/user_avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/models/chat_session.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_history_drawer.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_input.dart';
import 'package:syntrace/features/chat/presentation/widgets/typing_indicator.dart';
import 'package:syntrace/features/intro/presentation/widgets/intro_cinematic_scene.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_duration.dart';
import 'package:syntrace/features/projects/presentation/widgets/create_project/project_wizard_progress.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:syntrace/features/auth/presentation/widgets/auth_branding_panel.dart';
import 'package:syntrace/features/auth/presentation/widgets/auth_screen_layout.dart';
import 'package:syntrace/features/chat/presentation/widgets/jarvis_welcome.dart';
import 'package:syntrace/features/onboarding/presentation/widgets/onboarding_progress.dart';
import 'package:syntrace/features/tasks/data/models/task_model.dart';
import 'package:syntrace/features/tasks/presentation/widgets/task_card.dart';
import 'package:syntrace/shared/widgets/design_system/directory_panel.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_directory.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:syntrace/shared/widgets/design_system/workspace_record_row.dart';
import 'package:syntrace/shared/widgets/layouts/directory_search.dart';

void main() {
  testWidgets('Notification tabs wrap with large phone text', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    bool? selection;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 540), textScaler: TextScaler.linear(1.8),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: InboxSwitch(
              labels: const ('Inbox', 'Preferences'),
              selected: false,
              onChanged: (value) => selection = value,
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Preferences'));
    await tester.pumpAndSettle();
    expect(selection, isTrue);
    expect(tester.takeException(), isNull);
  });


  for (final size in [const Size(320, 540), const Size(740, 300)]) {
    testWidgets('Client filter searches and resets at $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      String? selected;
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: const TextScaler.linear(1.4)),
          child: Scaffold(
            body: ClientFilterSheet(
              clients: {
                for (var i = 0; i < 150; i++) 'id-$i': 'Client $i',
              },
              selectedId: 'id-4',
              onSelect: (value) => selected = value,
            ),
          ),
        ),
      ));
      expect(find.byKey(const ValueKey('id-149')), findsNothing);
      final search = find.byType(TextField);
      await tester.enterText(search, 'missing');
      await tester.pumpAndSettle();
      expect(find.text('No matching clients'), findsOneWidget);
      await tester.enterText(search, 'CLIENT 149');
      await tester.pumpAndSettle();
      final result = find.byKey(const ValueKey('id-149'));
      await tester.ensureVisible(result);
      await tester.pumpAndSettle();
      await tester.tap(result);
      expect(selected, 'id-149');
      final all = find.byKey(const ValueKey(''));
      await tester.ensureVisible(all);
      await tester.pumpAndSettle();
      await tester.tap(all);
      expect(selected, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Portfolio ring settles and respects reduced motion', (tester) async {
    Widget ring(bool reduce) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduce),
      child: const Center(
        child: SizedBox.square(
          dimension: 104,
          child: PortfolioRing(
            counts: {ProjectApiStatus.completed: 2, ProjectApiStatus.inProgress: 3},
            track: Color(0xffdddddd),
          ),
        ),
      ),
    );
    await tester.pumpWidget(ring(false));
    expect(find.byType(TweenAnimationBuilder<double>), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.pumpWidget(ring(true));
    expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A press animates once without consuming the action', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WorkspaceHover(
          child: TextButton(
            onPressed: () => taps++,
            child: const Text('View record'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('View record'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });


  test('Notification targets check source, payload and current grants', () {
    const id = '03c011e1-0b64-49c7-a55b-a4b581592afd';
    WorkspaceNotification notice(String source, String type, String resource,
        {String project = id}) => WorkspaceNotification.fromJson({
      'id': '1', 'source': source, 'eventType': type,
      'projectId': project, 'resourceId': resource, 'isRead': false,
    });
    final grants = {'Projects.Read', 'GitHub.ReadActivity', 'Jira.Read', 'Tasks.Read'};
    final git = notice('github', 'push', 'binding');
    expect(git.projectTarget(grants.contains), id);
    expect(git.projectTarget({'Projects.Read'}.contains), isNull);
    expect(notice('internal', 'membership.changed', '').projectTarget(grants.contains), id);
    expect(notice('internal', 'membership.removed', '').projectTarget(grants.contains), isNull);
    expect(notice('github', 'push', '', project: '../other').projectTarget(grants.contains), isNull);
    final jira = notice('jira', 'issue', 'SYN-42');
    expect(jira.issueTarget(grants.contains), 'SYN-42');
    expect(jira.projectTarget(grants.contains), isNull);
    expect(notice('jira', 'issue', 'SYN-42/other').issueTarget(grants.contains), isNull);
    grants.remove('Tasks.Read');
    expect(jira.issueTarget(grants.contains), isNull);
  });

  test('Audit actor filter does not mistake a target for an actor', () {
    final event = AuditEntry(
      id: 5,
      operation: 'Authorization.RolePermissionsChanged',
      occurredAtUtc: DateTime.utc(2026),
      employeeId: 'staff-14',
      targetId: 'staff-16',
      targetType: 'WorkspaceRole',
      statusCode: 403,
    );
    expect(event.matchesSearch('role permissions', failedOnly: true), isTrue);
    expect(event.matchesSearch('403', failedOnly: true, actor: 'staff-14'), isTrue);
    expect(event.matchesSearch('staff-16', failedOnly: false, actor: 'staff-16'), isFalse);
    expect(event.matchesSearch('workspacerole', failedOnly: false), isTrue);
    expect(event.matchesSearch('absent', failedOnly: false), isFalse);
  });

  test('Photos are scoped and invalid uploads are rejected before decoding', () {
    const a = CacheScope(tenantId: 'org', userId: 'a.b');
    const b = CacheScope(tenantId: 'org.a', userId: 'b');
    const c = CacheScope(tenantId: 'other', userId: 'a.b');
    expect({ProfilePhoto.key(a), ProfilePhoto.key(b), ProfilePhoto.key(c)}, hasLength(3));
    expect(ProfilePhoto.accepts(Uint8List(4)), isFalse);
    expect(ProfilePhoto.accepts(Uint8List(24)), isFalse);
    final header = Uint8List.fromList([255, 216, 255, ...List.filled(9, 0)]);
    expect(ProfilePhoto.accepts(header), isTrue);
    final tooLarge = Uint8List(5 * 1024 * 1024 + 1)..setAll(0, header);
    expect(ProfilePhoto.accepts(tooLarge), isFalse);
  });

  testWidgets('Opening a notification and toggling read are distinct actions',
      (tester) async {
    var opened = 0;
    var marked = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WorkspaceNotificationCard(
          notification: const WorkspaceNotification(
            id: 'notice', source: 'jira', eventType: 'event', title: 'Jira activity',
            description: 'Issue updated', isRead: false,
          ),
          openLabel: 'Open Jira issue',
          onOpen: () => opened++,
          onToggleRead: () => marked++,
        ),
      ),
    ));
    await tester.tap(find.byTooltip('Mark read'));
    await tester.pumpAndSettle();
    expect(marked, 1);
    expect(opened, 0);
    await tester.tap(find.text('Jira activity'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(320, 540), const Size(740, 320), const Size(1180, 720)]) {
    testWidgets('Project search returns an eligible project at $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      String? chosen;
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: const TextScaler.linear(1.5)),
          child: Scaffold(
            body: ProjectChoices(
              projects: [
                const ProjectApiModel(id: 'bad', name: 'Missing client', clientId: ''),
                for (var i = 0; i < 90; i++)
                  ProjectApiModel(id: '$i', name: 'Project $i', clientId: 'client'),
              ],
              requireClient: true,
              onClose: () {},
              onSelected: (project) => chosen = project.id,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Missing client'), findsNothing);
      await tester.enterText(find.byType(TextField), 'missing client');
      await tester.pumpAndSettle();
      expect(find.text('No matching projects.'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'project 89');
      await tester.pumpAndSettle();
      final row = find.widgetWithText(ListTile, 'Project 89');
      expect(row, findsOneWidget);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      expect(chosen, '89');
      expect(tester.takeException(), isNull);
    });
  }


  for (final (width, height, scale) in [
    (320.0, 568.0, 1.6),
    (390.0, 844.0, 1.0),
    (740.0, 360.0, 1.2),
    (1280.0, 800.0, 1.0),
  ]) {
    testWidgets('Detail actions and wizard fit $width x $height', (tester) async {
      final size = Size(width, height);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var pressed = false;
      await tester.pumpWidget(MaterialApp(
        theme: scale > 1 ? ThemeData.dark() : ThemeData.light(),
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
          child: WorkspaceDetailScaffold(
            appBar: AppBar(title: const Text('Details')),
            body: ListView(
              padding: const EdgeInsets.all(14),
              children: [
                const ProjectWizardProgress(currentStep: 2),
                const WorkspaceBanner(
                  title: 'Team workspace',
                  description: 'Review the selected integrations before saving.',
                  mark: Icon(Icons.business_outlined),
                ),
                FilledButton(
                  onPressed: () => pressed = true,
                  child: const Text('Continue'),
                ),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      if (width < 600 || height < 540) {
        expect(find.text('Step 3 of 4   ·   Integrations'), findsOneWidget);
      } else {
        expect(find.text('Integrations'), findsOneWidget);
      }
      await tester.ensureVisible(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      expect(pressed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Composer receives a draft at $width x $height', (tester) async {
      final size = Size(width, height);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final sent = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
            child: ChatInput(onSend: (message, quotes) async {
              sent.add(message);
              return false;
            }),
          ),
        ),
      ));
      await tester.enterText(find.byType(TextField), 'Check the notes');
      await tester.pump();
      await tester.tap(find.byTooltip('Send message'));
      await tester.pump();
      expect(sent, ['Check the notes']);
      expect(find.text('Check the notes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('History search reaches a conversation outside the viewport',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? opened;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChatHistoryPanel(
          sessions: [
            for (var i = 0; i < 125; i++)
              ChatSession(id: '$i', title: 'Session $i', lastMessageAt: DateTime.now()),
          ],
          onNewChat: () {},
          onSessionTap: (session) => opened = session.id,
        ),
      ),
    ));
    expect(find.text('Session 124'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Session 124');
    await tester.pump();
    final result = find.widgetWithText(ListTile, 'Session 124');
    expect(result, findsOneWidget);
    expect(find.byKey(const ValueKey('123')), findsNothing);
    await tester.ensureVisible(result);
    await tester.pumpAndSettle();
    await tester.tap(result);
    expect(opened, '124');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Reduced motion leaves no running intro or typing ticker',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Column(
            children: [
              Expanded(child: IntroScene(index: 0, active: true)),
              TypingIndicator(),
            ],
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Meeting clock starts and freezes with the same widget key',
      (tester) async {
    final start = DateTime.utc(2026, 1, 1);
    Widget clock(DateTime? end) => MaterialApp(
      home: Scaffold(body: MeetingDuration(startedAt: start, endedAt: end)),
    );
    await tester.pumpWidget(clock(null));
    await tester.pumpWidget(clock(start.add(const Duration(seconds: 65))));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('00:01:05'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  for (final (width, scale) in [
    (320.0, 1.6), (390.0, 1.0), (960.0, 1.0), (1366.0, 1.0),
  ]) {
    testWidgets('Auth layout and actions at $width', (tester) async {
      final size = Size(width, 740);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
          child: AuthScreenLayout(
            title: 'Welcome back',
            subtitle: 'Sign in to your workspace',
            formFields: const [TextField()],
            submitButton: FilledButton(
              onPressed: () => taps++,
              child: const Text('Sign in'),
            ),
            footer: const Text('Account support'),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(AuthBrandingPanel),
          width >= 900 ? findsOneWidget : findsNothing);
      await tester.ensureVisible(find.text('Sign in'));
      await tester.tap(find.text('Sign in'));
      expect(taps, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Task layout and actual labels at $width', (tester) async {
      final size = Size(width, 740);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var opened = false;
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
            child: SingleChildScrollView(
              child: Column(children: [
                const TaskColumnHeader(),
                TaskCard(
                  task: const TaskModel(
                    id: '1', projectId: 'p', key: 'SYNT-32',
                    title: 'Review linked requirements',
                    priority: 'High', status: 'Pending review',
                    assigneeName: 'Reviewer', projectNames: ['Engineering'],
                  ),
                  onTap: () => opened = true,
                ),
              ]),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('PRIORITY'), width >= 660 ? findsOneWidget : findsNothing);
      expect(find.text('Pending review'), findsOneWidget);
      expect(find.text('Engineering'), findsOneWidget);
      await tester.tap(find.text('Review linked requirements'));
      expect(opened, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Jarvis keeps all prompt callbacks on a wide screen', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final sent = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: JarvisWelcome(onPrompt: sent.add)),
    ));
    await tester.pumpAndSettle();
    for (final prompt in JarvisWelcome.prompts) {
      await tester.tap(find.text(prompt.$2));
      await tester.pumpAndSettle();
    }
    expect(sent, orderedEquals(JarvisWelcome.prompts.map((p) => p.$3)));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Setup progress honors reduced motion', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: OnboardingProgress(currentStep: 1, totalSteps: 5),
        ),
      ),
    ));
    expect(find.text('STEP 2 OF 5'), findsOneWidget);
    final bars = find.descendant(
      of: find.byType(OnboardingProgress), matching: find.byType(AnimatedContainer),
    );
    expect(bars, findsNWidgets(5));
    for (final bar in tester.widgetList<AnimatedContainer>(bars)) {
      expect(bar.duration, Duration.zero);
    }
  });

  for (final width in [320.0, 390.0, 760.0, 960.0, 1440.0]) {
    for (final scale in [1.0, 1.8]) {
      testWidgets('Client directory at width $width and scale $scale', (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 830));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        var opened = 0;
        await tester.pumpWidget(MaterialApp(
          theme: scale == 1 ? ThemeData.light() : ThemeData.dark(),
          home: Scaffold(body: MediaQuery(
            data: MediaQueryData(size: Size(width, 830),
              textScaler: TextScaler.linear(scale)),
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: width > 760 ? 126 : 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const WorkspaceDirectoryMetrics(metrics: [
                    ('All clients', 18), ('Active', 12),
                    ('Archived', 5), ('Blocked', 1),
                  ]),
                  const DirectoryPanel(kind: DirectoryKind.clients, count: 1),
                  WorkspaceRecordRow(
                    directory: DirectoryKind.clients,
                    title: 'Example Studio',
                    contact: 'test@example.org',
                    subtitle: 'test@example.org',
                    icon: Icons.business,
                    metadata: const DirectoryText('0000'),
                    status: const Text('Active account'),
                    last: true,
                    onTap: () => opened++,
                  ),
                ]),
            ),
          )),
        ));
        await tester.pumpAndSettle();
        final desktop = width > 760 && scale == 1;
        expect(find.text('EMAIL'), desktop ? findsOneWidget : findsNothing);
        expect(find.text('View'), desktop ? findsOneWidget : findsNothing);
        expect(find.text('test@example.org'), findsOneWidget);
        await tester.ensureVisible(find.text('Example Studio'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Example Studio'));
        expect(opened, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Reduced motion bypasses entrance animations', (tester) async {
    await tester.pumpWidget(const MediaQuery(
      data: MediaQueryData(disableAnimations: true),
      child: WorkspaceArrival(child: SizedBox(width: 8)),
    ));
    expect(find.byType(Opacity), findsNothing);
  });

  test('Leaving the previous screen does not clear the next search', () {
    final bus = DirectoryBus();
    final first = DirectoryTarget(TextEditingController(), 'Team', (_) {});
    final second = DirectoryTarget(TextEditingController(), 'Clients', (_) {});
    bus.value = first;
    bus.value = second;
    bus.release(first);
    expect(bus.value, same(second));
    bus.release(second);
    expect(bus.value, isNull);
    bus.dispose();
    first.controller.dispose();
    second.controller.dispose();
  });
}
