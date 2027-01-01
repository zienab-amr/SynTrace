import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/realtime/signalr_client.dart';
import 'package:syntrace/core/realtime/signalr_config.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/auth/data/models/auth_models.dart';

const origin = 'http://127.0.0.1:18993';

Future<Map> call(String path, {String? bearer, Map? body, bool get = false,
    Set<int> accepted = const {200}}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final uri = Uri.parse('$origin/lab/$path');
    final req = await client.openUrl(get ? 'GET' : 'POST', uri);
    req.followRedirects = false;
    if (bearer != null) req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close().timeout(const Duration(seconds: 15));
    final value = await utf8.decoder.bind(res).join();
    if (!accepted.contains(res.statusCode)) {
      throw StateError('Lab ${path.split('/').first} returned ${res.statusCode}');
    }
    return res.statusCode == 200 ? jsonDecode(value) as Map : {};
  } finally {
    client.close(force: true);
  }
}

Future<AuthResponse> signIn(String name, String pass) async {
  if (pass.isEmpty) throw StateError('Temporary test account is missing');
  final response = await call('login', body: {'email': '$name@meeting.invalid', 'password': pass});
  return AuthResponse.fromJson(Map<String, dynamic>.from(response));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('SQL session and real private meeting notifications', (tester) async {
    expect(SignalRConfig.projectStatusUrl, '$origin/hubs/project-status');
    final host = await signIn('host', const String.fromEnvironment('LAB_HOST_PASS'));
    final peer = await signIn('member', const String.fromEnvironment('LAB_MEMBER_PASS'));
    final user = host.extractUser(fallbackEmail: 'host@meeting.invalid', fallbackName: 'Host')!;
    final service = CurrentUserService.instance;
    await service.establishSession(user, host, expectedGeneration: CacheSession.instance.generation);
    final client = SignalRClient(url: SignalRConfig.projectStatusUrl);
    try {
      final mid = (await call('start', bearer: host.accessToken))['id'] as String;
      await call('state/$mid', get: true, bearer: peer.accessToken, accepted: {403, 404});
      print('LAB Android signed in both accounts and rejected participant read');
      final updates = StreamController<Map>.broadcast();
      client.on('meetingRoomChanged', (arguments) {
        if (arguments != null && arguments.length == 1 && arguments.first is Map) {
          updates.add(arguments.first as Map);
        }
      });
      Future<Map> waitFor(String status) => updates.stream
          .firstWhere((row) => row['meetingStatus'] == status)
          .timeout(const Duration(seconds: 14));
      for (var n = 0; n < 2; n++) {
        if (n != 0) await client.disconnect();
        await client.connect();
        expect(client.isConnected, isTrue);
        final acknowledged = waitFor('Active');
        await client.invoke('WatchMeeting', arguments: [mid]);
        final event = await acknowledged;
        expect(event['meetingId'], mid);
        expect(event.keys.toSet(), {'meetingId', 'transcriptSequence', 'analyzedSequence',
            'isBusy', 'meetingStatus', 'processingStatus'});
        print('LAB Android SignalR subscription ${n+1} active');
      }
      final end = waitFor('Ended');
      final watch = Stopwatch()..start();
      await call('end/$mid', bearer: host.accessToken);
      expect((await end)['meetingId'], mid);
      final state = await call('state/$mid', get: true, bearer: host.accessToken);
      expect(state['meetingStatus'], 'Ended');
      print('LAB Android SignalR end and private read ms ${watch.elapsedMilliseconds}');
      await call('logout', bearer: host.accessToken, body: {'refreshToken': host.refreshToken});
      await call('state/$mid', get: true, bearer: host.accessToken, accepted: {401});
      await updates.close();
      print('LAB Android revoked session rejected');
    } finally {
      await client.dispose();
      await service.clearUser();
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
