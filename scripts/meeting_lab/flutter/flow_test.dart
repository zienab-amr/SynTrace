// Android only. Exercise the application screens against an isolated SQL-backed host.
// The disposable host has no outbound Jira transport or customer credentials.
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/features/live_meetings/presentation/screens/live_meeting_call_screen.dart';
import 'package:syntrace/features/live_meetings/presentation/screens/project_live_meetings_screen.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_publication_repository.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/call/meeting_controls_bar.dart';
import 'package:syntrace/features/live_meetings/presentation/widgets/copilot/meeting_intelligence_panel.dart';
import 'realtime_test.dart' as sessions;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Create meeting, consent, review and verify publication', (tester) async {
    const observing = bool.fromEnvironment('OBSERVE_LONG');
    String stage = 'initialization';
    void mark(String text) {
      stage = text;
      print('LAB mobile $stage');
    }
    final api = ApiClient.instance..init();
    expect(api.dio.options.baseUrl, startsWith('${sessions.origin}/api'));
    SecurityContext.defaultContext.setTrustedCertificatesBytes(
      base64Decode(const String.fromEnvironment('LAB_CERT')),
    );
    var attempts = 0;
    var created = 0;
    var joined = false;
    var privateReads = 0;
    var sawQuestion = false;
    var sawSource = false;
    var projectLists = 0;
    var lost = false;
    var completed = false;
    String id = '';
    api.dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final uri = options.uri;
        if (uri.origin != sessions.origin) {
          return handler.reject(DioException(requestOptions: options));
        }
        if (uri.path.endsWith('/execute')) attempts++;
        if (uri.path == '/api/projects') projectLists++;
        handler.next(options);
      },
      onResponse: (response, handler) {
        final req = response.requestOptions;
        final path = req.uri.path;
        final code = response.statusCode;
        final tag = path.split('/').last;
        if (code != 200 || req.method == 'POST') {
          print('LAB mobile HTTP ${req.method} ${tag.length > 20 ? "resource" : tag} $code');
        }
        if (path == '/api/meeting-rooms' && code == 201) {
          id = response.data['id'] as String;
          created++;
        }
        if (path == '/api/meeting-rooms/$id/join' && code == 200) {
          joined = response.data['transcriptionConsent'] == true;
        }
        if (path == '/api/meeting-rooms/$id/copilot' && code == 200 &&
            response.data['meetingId'] == id && response.data['suggestions'] is List) {
          privateReads++;
          sawQuestion |= (response.data['suggestions'] as List).any((row) =>
              row['kind'] == 'missing' && row['lines'].toString() == '[1]' &&
              row['text'].toString().contains('inventory reports'));
        }
        if (path == '/api/meeting-rooms/$id/finalization' && code == 200 &&
            response.data['meetingId'] == id &&
            '${response.data["meetingStatus"]}'.toLowerCase() == 'ended') {
          sawSource |= response.data['processingStatus'] == 'Completed' &&
              (observing ? response.data['transcriptSequence'] > 1 : response.data['transcriptSequence'] == 1) &&
              response.data['captureIncomplete'] == false &&
              response.data['analysisSourceId'].toString().startsWith('live-room-');
        }
        if (path.endsWith('/execute') && code == 200 && !lost &&
            response.data['jiraKey'] == 'LAB-101' &&
            response.data['state'] == 'completionPending') {
          lost = true;
          return handler.reject(DioException(
            requestOptions: req, type: DioExceptionType.connectionError,
          ));
        }
        if (path.endsWith('/complete') && code == 200) {
          completed = response.data['aiCompletionSynced'] == true;
        }
        handler.next(response);
      },
      onError: (e, handler) {
        print('LAB mobile transport ${e.type.name} ${e.response?.statusCode}');
        handler.next(e);
      },
    ));
    final host = await sessions.signIn('host', const String.fromEnvironment('LAB_HOST_PASS'));
    final user = host.extractUser(fallbackEmail: 'host@meeting.invalid', fallbackName: 'Host')!;
    await CurrentUserService.instance.establishSession(user, host,
        expectedGeneration: CacheSession.instance.generation);
    final project = await sessions.call('project', get:true, bearer:host.accessToken);
    final permissions = PermissionRuntime.instance..initialize();
    for (var n=0; n<100 && permissions.cubit.state.snapshot==null; n++) {
      await tester.pump(const Duration(milliseconds:100));
    }
    if (!observing) expect(MeetingPublicationRepository.canAccess(permissions.cubit.allows), isTrue);
    mark('authenticated and loaded real permissions');

    Future<void> waitFor(Finder f, String name, {int limit=150}) async {
      for (var i=0; i<limit; i++) {
        await tester.pump(const Duration(milliseconds:100));
        if (f.evaluate().isNotEmpty) {
          await tester.pump(const Duration(milliseconds:400));
          if (f.evaluate().isNotEmpty) return;
        }
        if (i==28 && find.byType(Scrollable).evaluate().isNotEmpty) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0,-260));
        }
      }
      print('LAB mobile missing $name after $stage');
      fail('Missing $name');
    }

    Future<void> press(String name, {Finder? target}) async {
      final f = target ?? find.text(name);
      await waitFor(f,name);
      await tester.ensureVisible(f.first);
      await tester.pump(const Duration(milliseconds:350));
      await tester.tap(f.first);
      await tester.pump(const Duration(milliseconds:400));
      mark('tapped $name');
    }

    await tester.pumpWidget(MaterialApp(
      theme:ThemeData(extensions:const [AppThemeExtension.light]),
      builder: (context, child) => MeetingSessionHost(child:child!),
      home:ProjectLiveMeetingsScreen(projectId:project['projectId'] as String),
    ));
    await press('New meeting');
    await tester.enterText(find.byType(TextFormField).first,observing ? 'Checkout reliability and recovery' : 'Inventory automation');
    await press('Create meeting');
    await press('Allow transcription');
    expect(created,1);
    expect(joined,isFalse);
    await press('Start and join meeting');
    await waitFor(find.text('Jarvis'),'call controls', limit:320);
    expect(joined,isTrue);
    await waitFor(find.byTooltip('More'),'More',limit:250);
    // The end action is installed only when LiveKit and host capabilities are ready.
    final bar = find.byType(MeetingControlsBar);
    for (var i=0;i<320;i++) {
      if (bar.evaluate().isNotEmpty && tester.widget<MeetingControlsBar>(bar).onEnd != null) break;
      await tester.pump(const Duration(milliseconds:100));
    }
    expect(tester.widget<MeetingControlsBar>(bar).onEnd, isNotNull);
    mark('LiveKit connected with host controls');
    await press('Jarvis');
    final connected = find.text('Live updates connected');
    await waitFor(connected, 'SignalR watch in the call', limit:300);
    Future<Map> progress(int through, int cards) =>
        sessions.call('timing/$id', bearer:host.accessToken, body:{'through':through, 'cards':cards});
    if (observing) {
      final panel = find.byType(MeetingIntelligencePanel);
      var last = -1;
      var idle = 0;
      final elapsed = Stopwatch()..start();
      while (elapsed.elapsed < const Duration(minutes:28)) {
        await tester.pump(const Duration(milliseconds:160));
        final controller = tester.widget<MeetingIntelligencePanel>(panel).controller;
        final through = controller.analyzedSequence;
        final label = find.text('Analyzed $through / ${controller.transcriptSequence} transcript segments');
        if (label.evaluate().isEmpty || !controller.canUseCopilot || controller.error != null) continue;
        if (through == last && ++idle < 8) continue;
        idle = 0;
        last = through;
        if ((await progress(through, controller.suggestions.length))['finish']==true) break;
      }
      expect(last, greaterThan(0));
      expect(privateReads, greaterThan(1));
      mark('long live analysis reached $last');
    } else {
      for (var i=0;i<420 && !sawQuestion;i++) {
        await tester.pump(const Duration(milliseconds:100));
      }
      expect(sawQuestion,isTrue);
      expect(privateReads, greaterThan(0));
      mark('SignalR watch acknowledged and private copilot read verified');
    }
    Navigator.of(tester.element(connected.first)).pop();
    await tester.pump(const Duration(milliseconds:550));
    await press('More',target:find.byTooltip('More'));
    await press('End for everyone');
    if (observing) await progress(-1, 0);
    await press('End meeting');
    if (observing) {
      final clock = Stopwatch()..start();
      while (clock.elapsed < const Duration(minutes:35) && find.text('Open meeting review').evaluate().isEmpty) {
        await tester.pump(const Duration(milliseconds:350));
      }
      expect(find.text('Open meeting review'), findsWidgets);
      expect(sawSource, isTrue);
      expect(attempts, 0);
      await progress(-2, 0);
      mark('flow completed through live review availability');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds:1));
      return;
    }
    await waitFor(find.text('Open meeting review'),'server review',limit:720);
    expect(sawSource,isTrue);
    mark('verified the created room and real sealed source');
    await press('Open meeting review');
    await press('Review items (1)');
    await press('Approve');
    await press('Jira drafts (1)');
    await press('approve inventory draft',target:find.textContaining('Approve draft: '));
    await press('Submit review');
    await press('Review publication');
    await press('Prepare publication');
    await press('Stage reviewed plan');
    await press('Confirm');
    await press('Send this step to Jira');
    await press('Cancel');
    expect(attempts,0);
    await press('Send this step to Jira');
    await press('Confirm');
    await waitFor(find.text('Synchronize completion'),'pending completion');
    expect(lost,isTrue);
    expect(attempts,1);
    expect(find.text('Send this step to Jira'),findsNothing);
    await press('Synchronize completion');
    await press('Confirm');
    await waitFor(find.text('Publication completed and synchronized'),'sync');
    expect(completed,isTrue);
    expect(projectLists,0);
    expect(attempts,1);
    expect(find.text('Send this step to Jira'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds:1));
    mark('flow completed');
  }, timeout: const Timeout(Duration(minutes:65)));
}
