// Opt-in, deployed SynTrace only. Never seed or emulate the Jira connection.
// Account material is injected into the isolated app sandbox only at runtime.
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/features/auth/data/auth_repository.dart';
import 'package:syntrace/features/auth/data/models/auth_models.dart';
import 'package:syntrace/features/meetings/data/models/meeting_draft_review_request.dart';
import 'package:syntrace/features/meetings/data/models/meeting_publication_models.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_publication_repository.dart';
import 'package:syntrace/features/meetings/presentation/screens/meeting_publication_screen.dart';
import 'package:syntrace/features/projects/data/projects_repository.dart';

const server = 'https://jackeline-cibarious-supergallantly.ngrok-free.dev';
const site = 'https://syntrace.atlassian.net';
const project = 'SYNTECH';
const taskType = '10077';
const runName = 'Flutter OAuth test - receipt recovery - 8cf270b4';
const excerpt = 'We agreed that a lost response after Jira publication must trigger a status check. '
    'The Flutter application must not resend the same approved task automatically.';
const title = '[Flutter OAuth test] Verify recovery after a lost Jira response';
const description = 'Synthetic checkout reliability review. If the connection drops after Jira accepts a task, '
    'Flutter should check the publication status before offering any further action. '
    'Test issue only. No team action or customer contact is requested.';
const acceptance = 'After two synchronizations, the approved draft still refers to exactly one Jira issue.';
const dispatch = bool.fromEnvironment('SYNTECH_ONE_ISSUE');

void require(bool ok, String point) {
  if (!ok) throw StateError(point);
}
void metric(String result) => print('SYNTECH_CHECK $result');

Future<AuthResponse> authenticate() async {
  final input = File('/data/data/com.example.mobile.syntechcheck/files/credentials.json');
  await input.parent.create(recursive:true);
  await File('${input.parent.path}/login-ready').writeAsString('ready');
  metric('waiting');
  for (var i = 0; i < 600 && !await input.exists(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  final raw = await input.readAsString();
  await input.delete();
  final data = jsonDecode(raw) as Map;
  final result = await AuthRepository().login(
    LoginRequest(email: data['email'] as String, password: data['password'] as String),
  );
  require(result.success && result.data != null, 'login');
  return result.data!;
}

Future<void> verifySite(ApiClient api) async {
  final response = await api.get(ApiEndpoints.jiraSyncStatus, options: Options(extra: {'allow_retry': false}));
  require(response.statusCode == 200 && response.data is Map &&
    {site, '$site/'}.contains(response.data['site']) && response.data['lastSyncedAt'] != null, 'site');
}

Future<void> check(WidgetTester tester) async {
  final api = ApiClient.instance..init();
  require(Platform.isAndroid && api.dio.options.baseUrl == '$server/api' &&
      MeetingContractRepository.enabled && (!dispatch || MeetingPublicationRepository.executionReleaseApproved),
      'configuration');
  var armed = false;
  var attempts = 0;
  var wrote = false;
  var staged = false;
  var executionMs = 0;
  Map? plan;
  Map? receipt;
  final watch = Stopwatch();
  api.dio.interceptors.insert(0, InterceptorsWrapper(
    onRequest: (request, next) {
      request.followRedirects = false;
      request.extra['allow_retry'] = false;
      final path = request.uri.path;
      final sending = path.endsWith('/execute');
      if (request.uri.origin != server || !path.startsWith('/api/') ||
          (sending && (!armed || !staged || attempts != 0 || !dispatch ||
           !path.endsWith('/publication/steps/0/execute'))) ||
          (!dispatch && request.method != 'GET' && path != '/api/Auth/login' &&
           path != '/api/Auth/logout')) {
        return next.reject(DioException(requestOptions:request));
      }
      if (sending) {
        armed = false;
        attempts++;
        watch.start();
      }
      next.next(request);
    },
    onResponse: (res, next) {
      final path = res.requestOptions.uri.path;
      if (res.statusCode == 200 && res.data is Map) {
        if (path.endsWith('/publish/prepare')) plan = res.data as Map;
        if (path.endsWith('/publish/stage')) receipt = res.data as Map;
        if (path.endsWith('/execute')) {
          executionMs = watch.elapsedMilliseconds;
          wrote = true;
        }
      }
      next.next(res);
    },
  ));
  final auth = await authenticate();
  final service = CurrentUserService.instance;
  await service.establishSession(auth.extractUser()!, auth, expectedGeneration: CacheSession.instance.generation);
  final permissions = PermissionRuntime.instance..initialize();
  for (var i = 0; i < 200 && permissions.cubit.state.snapshot == null; i++) {
    await tester.pump(const Duration(milliseconds:100));
  }
  bool allowed() => MeetingPublicationRepository.canAccess(permissions.cubit.allows);
  require(allowed() && ['Meetings.Edit', 'Meetings.Create', 'Meetings.Approve', 'Meetings.ReadPending']
      .every(permissions.cubit.allows), 'permissions');
  await verifySite(api);
  final projects = ProjectsRepository();
  final mapping = (await projects.getJiraProjectOptions()).singleWhere((p) => p.key == project);
  final local = (await projects.getProjects()).singleWhere((p) => p.jiraProjectId == mapping.id);
  final contract = MeetingContractRepository();
  final existing = (await contract.list(local.id)).where((m) => m['title'] == runName).toList();
  require(existing.isEmpty, 'existing-source');
  metric('site-project-permissions-verified');
  if (!dispatch) return;

  // This is a separate real submission of an excerpt to the deployed app.
  // Do not create synthetic records in any other project or edit a prior meeting.
  final analysis = Stopwatch()..start();
  var meeting = await contract.create(projectId:local.id, sourceType:'note',
    title:runName, date:DateTime.now().toUtc(), text:excerpt);
  final id = meeting['sourceId'] as String;
  metric('submitted');
  for (var n = 0; n < 360 && meeting['status'] == 'processing'; n++) {
    await Future<void>.delayed(const Duration(seconds:3));
    meeting = await contract.get(id);
  }
  require(meeting['sourceId']==id && meeting['projectKey']==local.id && meeting['title']==runName &&
      meeting['status']=='pending_review' && meeting['analysisError']==null, 'analysis');
  metric('analysis-ms=${analysis.elapsedMilliseconds}');
  final items = (meeting['items'] as List).cast<Map>();
  require(items.isNotEmpty && items.length <= 3 && items.every((item) =>
      item['status']=='pending' && item['needsReview'] == false &&
      (item['evidence'] as String).length >= 12 && excerpt.contains(item['evidence'] as String) &&
      RegExp(r'jira|publication|approved task|status check|resend',caseSensitive:false)
          .hasMatch(item['text'] as String)), 'evidence');
  final draft = items.expand((item) => (item['drafts'] as List).cast<Map>()).single;
  require(draft['status']=='pending' && draft['jiraKey']==null && draft['stale']==false,'pending-draft');
  final did = draft['id'] as String;
  meeting = await contract.review(id, approve: items.map((i)=>i['id'] as String).toList(),
      delete: const [],links: const {});
  Map readDraft(Map body) => (body['items'] as List).cast<Map>()
    .expand((item)=>(item['drafts'] as List).cast<Map>()).singleWhere((d) => d['id']==did);
  final pending = readDraft(meeting);
  require(meeting['status']=='approved' && pending['status']=='pending','review');
  meeting = await contract.reviewDraft(id, did, projectKey:local.id,
    request:MeetingDraftReviewRequest(expectedRevision:pending['revision'] as int,
      action:MeetingDraftAction.approve, title:title, description:description,
      acceptance:const [acceptance],subtasks:const []));
  final approved=readDraft(meeting);
  require(approved['title']==title && approved['status']=='approved' && approved['jiraKey']==null,
    'draft');
  final revision=approved['revision'] as int;
  metric('reviewed');

  Future<void> wait(bool Function() predicate) async {
    for (var n=0;n<1000;n++) {
      await tester.pump(const Duration(milliseconds:200));
      if (predicate()) {
        await tester.pump(const Duration(milliseconds:400));
        return;
      }
    }
    throw StateError('screen');
  }
  Future<void> tap(Finder f) async {
    await wait(() => f.evaluate().isNotEmpty);
    await tester.ensureVisible(f.first);
    await tester.pump(const Duration(milliseconds:300));
    await tester.tap(f.first);
    await tester.pump(const Duration(milliseconds:500));
  }
  Future<void> press(String name) => tap(find.text(name));
  await tester.pumpWidget(MaterialApp(theme:ThemeData(extensions:const [AppThemeExtension.light]),
    home:MeetingPublicationScreen(meetingId:id,draftId:did,meetingProjectKey:local.id,
      revision:revision,canPrepare:true,isAllowed:allowed,onMeetingReloaded:(_){ })));
  await wait(() {
    final button = find.ancestor(of:find.text('Prepare publication'),matching:find.byWidgetPredicate((w) => w is OutlinedButton && w.onPressed!=null));
    return button.evaluate().isNotEmpty;
  });
  await press('Prepare publication');
  await wait(()=>plan!=null);
  if (plan!['parentIssueTypeId']!=taskType) {
    require((plan!['parentIssueTypes'] as List).any((o)=>o['id']==taskType && o['name']=='Task'), 'type');
    await tap(find.byType(DropdownButton<String>));
    await tap(find.text('Task').last);
    plan=null;
    await press('Refresh preparation');
    await wait(()=>plan!=null);
  }
  final checked = plan!;
  require(checked['meetingId']==id && checked['draftId']==did && checked['expectedRevision']==revision &&
    checked['projectKey']==project && checked['parentIssueTypeId']==taskType && checked['title']==title &&
    checked['description']==description && (checked['acceptance'] as List).single==acceptance &&
    (checked['subtasks'] as List).isEmpty && checked['readyForStaging']==true &&
    checked['publicationEnabled']==true && checked['published']==false,'prepared');
  metric('prepared');
  await press('Stage reviewed plan');
  await press('Confirm');
  await wait(()=>receipt!=null);
  final ledger = MeetingPublicationStatus.fromJson(Map<String,dynamic>.from(receipt!),meetingId:id,draftId:did);
  require(ledger.steps.length==1 && ledger.revision==revision && ledger.enabled && ledger.canExecute(0) &&
      ledger.fingerprint==checked['payloadFingerprint'] && ledger.requestId==checked['requestId'],'ledger');
  staged = true;
  await verifySite(api);
  await press('Send this step to Jira');
  require(attempts==0,'confirmation');
  armed=true;
  await press('Confirm');
  await wait(()=>wrote);
  final publisher=MeetingPublicationRepository();
  final sent = await publisher.read(id,did,CancelToken());
  if (sent==null) throw StateError('missing ledger');
  require(attempts==1 && sent.samePlan(ledger) && sent.published &&
      RegExp(r'^SYNTECH-[0-9]+$').hasMatch(sent.jiraKey??''),'result');
  metric('created=${sent.jiraKey} execute-ms=$executionMs');
  if (sent.completionPending) {
    await press('Synchronize completion');
    await press('Confirm');
  }
  await wait(()=>find.text('Publication completed and synchronized').evaluate().isNotEmpty);
  final finalState=await publisher.read(id,did,CancelToken());
  final result=readDraft(await contract.get(id));
  require(finalState!=null && finalState.synced && finalState.samePlan(ledger) && finalState.jiraKey==sent.jiraKey &&
      result['jiraKey']==sent.jiraKey && attempts==1,'synchronization');
  metric('verified=${sent.jiraKey} through-sync-ms=${watch.elapsedMilliseconds}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('SYNTECH verified company publication', (tester) async {
    try {
      await check(tester);
    } on StateError catch (e) {
      const labels = {'login','site','configuration','permissions','existing-source','analysis','evidence',
        'pending-draft','review','draft','screen','type','prepared','ledger','confirmation','result','synchronization'};
      metric('stopped=${labels.contains(e.message) ? e.message : "invalid-state"}');
      rethrow;
    } on DioException catch (e) {
      metric('transport=${e.response?.statusCode??0}');
      rethrow;
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await CurrentUserService.instance.clearUser();
    }
  },timeout:const Timeout(Duration(minutes:35)));
}
