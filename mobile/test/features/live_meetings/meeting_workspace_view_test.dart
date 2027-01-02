import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/data/models/live_meeting_room.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/meeting_workspace_view.dart';

LiveMeetingRoom room(
  String title,
  LiveMeetingStatus status, {
  MeetingProcessingStatus processing = MeetingProcessingStatus.notStarted,
}) => LiveMeetingRoom(
  id: title,
  projectId: 'p',
  title: title,
  hostEmployeeId: 'e',
  isHost: false,
  status: status,
  processingStatus: processing,
  createdAtUtc: DateTime.utc(2026, 12, 14),
);

Widget page({
  List<LiveMeetingRoom> rooms = const [],
  bool canCreate = false,
  bool creating = false,
  Brightness brightness = Brightness.light,
  VoidCallback? onCreate,
  ValueChanged<LiveMeetingRoom>? onOpen,
  double scale = 1,
}) => MaterialApp(
  theme: ThemeData(brightness: brightness),
  home: Scaffold(
    body: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: MeetingWorkspaceView(
          rooms: rooms,
          page: 1,
          total: rooms.length,
          canCreate: canCreate,
          creating: creating,
          onCreate: onCreate ?? () {},
          onOpen: onOpen ?? (_) {},
          onRefresh: () async {},
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('groups authorized records by status and opens exact room', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(500, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final active = room('Planning', LiveMeetingStatus.active);
    LiveMeetingRoom? opened;
    await tester.pumpWidget(
      page(
        rooms: [
          room(
            'Previous',
            LiveMeetingStatus.ended,
            processing: MeetingProcessingStatus.completed,
          ),
          active,
          room('Next', LiveMeetingStatus.created),
        ],
        onOpen: (value) => opened = value,
      ),
    );
    expect(find.text('Live now'), findsOneWidget);
    expect(find.text('Other open meetings'), findsOneWidget);
    expect(find.text('Past meetings'), findsOneWidget);
    expect(find.text('Processing complete'), findsOneWidget);
    await tester.tap(find.text('Planning'));
    expect(opened, same(active));
  });

  testWidgets('does not offer creation without permission', (tester) async {
    await tester.pumpWidget(page());
    expect(find.text('New meeting'), findsNothing);
    expect(find.text('No meetings yet'), findsOneWidget);
  });

  testWidgets(
    'authorized creation dispatches once per tap and disables while busy',
    (tester) async {
      var calls = 0;
      await tester.pumpWidget(page(canCreate: true, onCreate: () => calls++));
      await tester.tap(find.text('New meeting'));
      expect(calls, 1);
      await tester.pumpWidget(
        page(canCreate: true, creating: true, onCreate: () => calls++),
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Creating...'),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets('narrow dark layout accommodates large text', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      page(
        rooms: [
          room(
            'A long planning meeting title for a narrow display',
            LiveMeetingStatus.active,
          ),
        ],
        canCreate: true,
        brightness: Brightness.dark,
        scale: 1.5,
      ),
    );
    await tester.drag(find.byType(ListView), const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
