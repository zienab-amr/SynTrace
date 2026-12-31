import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';

import '../models/live_meeting_room.dart';
import '../models/live_meeting_capabilities.dart';
import '../models/live_meeting_credentials.dart';

class LiveMeetingException implements Exception {
  const LiveMeetingException(this.message, {this.status});

  final String message;
  final int? status;
}

class LiveMeetingRepository {
  LiveMeetingRepository()
    : _guard = CacheSessionGuard.capture(
        CacheScope.fromCurrentUser() ??
            (throw StateError('Authentication required.')),
      );

  static const _base = '/meeting-rooms';

  final CacheSessionGuard _guard;
  final Set<CancelToken> _requests = {};

  bool _disposed = false;

  bool get isCurrent => !_disposed && _guard.isValid;

  void _ensureCurrent() {
    if (!isCurrent) {
      throw const LiveMeetingException(
        'Meeting access changed. Reopen the workspace.',
      );
    }
  }

  String _roomPath(String id) => '$_base/${Uri.encodeComponent(id)}';

  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, dynamic>? query,
    int expectedStatus = 200,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    _ensureCurrent();

    final token = CancelToken();
    _requests.add(token);

    try {
      final response = await ApiClient.instance.dio.request<dynamic>(
        path,
        data: body,
        queryParameters: query,
        cancelToken: token,
        options: Options(
          method: method,
          receiveTimeout: timeout,
          extra: {
            'allow_retry': false,
            'auth_generation': _guard.generation,
            'authorization_epoch': _guard.authorizationEpoch,
          },
        ),
      );

      _ensureCurrent();

      if (response.statusCode != expectedStatus) {
        throw _failure(response.statusCode);
      }

      return response.data;
    } on DioException catch (error) {
      _ensureCurrent();
      throw _failure(error.response?.statusCode);
    } finally {
      _requests.remove(token);
    }
  }

  LiveMeetingException _failure(int? status) {
    final message = switch (status) {
      400 => 'Invalid meeting request.',
      401 => 'Your session has expired.',
      403 => 'You do not have access to this meeting action.',
      404 => 'Meeting or project is unavailable.',
      409 => 'Meeting state changed. Refresh before retrying.',
      502 => 'The meeting provider could not complete the action.',
      503 => 'The meeting service is temporarily unavailable.',
      504 => 'Meeting request timed out. Refresh its status.',
      _ => 'Meeting request could not be confirmed.',
    };

    return LiveMeetingException(message, status: status);
  }

  Map _object(dynamic data) {
    if (data is! Map) {
      throw const FormatException('Invalid meeting response.');
    }

    return data;
  }

  LiveMeetingRoom _verifyRoom(dynamic data, String id) {
    final room = LiveMeetingRoom.fromJson(_object(data));

    if (room.id != id) {
      throw const FormatException('Meeting identity mismatch.');
    }

    return room;
  }

  Future<LiveMeetingRoom> create({
    required String projectId,
    required String title,
    required String requestId,
  }) async {
    final result = LiveMeetingRoom.fromJson(
      _object(
        await _request(
          'POST',
          _base,
          expectedStatus: 201,
          body: {
            'projectId': projectId,
            'title': title.trim(),
            'requestId': requestId,
          },
        ),
      ),
    );

    if (result.projectId != projectId) {
      throw const FormatException('Project identity mismatch.');
    }

    return result;
  }

  Future<LiveMeetingRoom> get(String id) async =>
      _verifyRoom(await _request('GET', _roomPath(id)), id);

  Future<Map> list({
    required String projectId,
    int page = 1,
    int pageSize = 20,
  }) async {
    final data = _object(
      await _request(
        'GET',
        _base,
        query: {'projectId': projectId, 'page': page, 'pageSize': pageSize},
      ),
    );

    final items = data['items'];

    if (items is! List ||
        data['page'] is! int ||
        data['pageSize'] is! int ||
        data['totalCount'] is! int) {
      throw const FormatException('Invalid meeting page.');
    }

    final rooms = items
        .map((item) => LiveMeetingRoom.fromJson(_object(item)))
        .toList(growable: false);

    if (rooms.any((room) => room.projectId != projectId)) {
      throw const FormatException('Meeting project mismatch.');
    }

    return {
      'items': rooms,
      'page': data['page'],
      'pageSize': data['pageSize'],
      'totalCount': data['totalCount'],
    };
  }

  Future<LiveMeetingCapabilities> capabilities(String id) async =>
      LiveMeetingCapabilities.fromJson(
        _object(await _request('GET', '${_roomPath(id)}/capabilities')),
      );

  Future<LiveMeetingRoom> start(String id) async =>
      _verifyRoom(await _request('POST', '${_roomPath(id)}/start'), id);

  Future<LiveMeetingCredentials> join(
    String id, {
    required bool? transcriptionConsent,
  }) async {
    final credentials = LiveMeetingCredentials.fromJson(
      _object(
        await _request(
          'POST',
          '${_roomPath(id)}/join',
          body: {
            if (transcriptionConsent != null)
              'transcriptionConsent': transcriptionConsent,
          },
        ),
      ),
    );

    if (credentials.meetingId != id || credentials.isExpired) {
      throw const LiveMeetingException(
        'Invalid or expired meeting credentials.',
      );
    }

    return credentials;
  }

  Future<void> leave(String id) async {
    await _request('POST', '${_roomPath(id)}/leave', expectedStatus: 204);
  }

  Future<LiveMeetingRoom> end(String id) async =>
      _verifyRoom(await _request('POST', '${_roomPath(id)}/end'), id);

  Future<LiveMeetingRoom> cancel(String id) async =>
      _verifyRoom(await _request('POST', '${_roomPath(id)}/cancel'), id);

  Future<Map> transcript(String id, {int after = 0, int take = 100}) async =>
      _object(
        await _request(
          'GET',
          '${_roomPath(id)}/transcript',
          query: {'after': after, 'take': take},
        ),
      );

  Future<Map> copilot(String id) async =>
      _object(await _request('GET', '${_roomPath(id)}/copilot'));

  Future<Map> ask(String id, String question) async {
    final text = question.trim();

    if (text.isEmpty || text.length > 400) {
      throw const LiveMeetingException(
        'Enter a question of up to 400 characters.',
      );
    }

    return _object(
      await _request(
        'POST',
        '${_roomPath(id)}/copilot/ask',
        timeout: const Duration(seconds: 190),
        body: {'question': text},
      ),
    );
  }

  Future<Map> dismiss(String id, String suggestionId) async => _object(
    await _request(
      'POST',
      '${_roomPath(id)}/copilot/dismiss',
      body: {'suggestionId': suggestionId},
    ),
  );

  Future<Map> wrapUp(String id) async =>
      _object(
        await _request(
          'POST',
          '${_roomPath(id)}/copilot/wrap-up',
          timeout: const Duration(seconds: 190),
        ),
      );

  Future<Map> updateConsent(String id, bool consent) async => _object(
    await _request(
      'PUT',
      '${_roomPath(id)}/consent',
      body: {'transcriptionConsent': consent},
    ),
  );

  Future<Map> invitations(String id, {int page = 1}) async => _object(
    await _request(
      'GET',
      '${_roomPath(id)}/invitations',
      query: {'page': page, 'pageSize': 20},
    ),
  );

  Future<Map> createInvitation(
    String id, {
    required int expiresInMinutes,
    required int maxUses,
  }) async => _object(
    await _request(
      'POST',
      '${_roomPath(id)}/invitations',
      body: {'expiresInMinutes': expiresInMinutes, 'maxUses': maxUses},
    ),
  );

  Future<Map> revokeInvitation(String id, String invitationId) async => _object(
    await _request(
      'POST',
      '${_roomPath(id)}/invitations/'
          '${Uri.encodeComponent(invitationId)}/revoke',
    ),
  );

  Future<Map> participants(String id, {int page = 1}) async => _object(
    await _request(
      'GET',
      '${_roomPath(id)}/participants',
      query: {'page': page, 'pageSize': 50},
    ),
  );

  Future<void> removeParticipant(String id, String participantId) async {
    await _request(
      'POST',
      '${_roomPath(id)}/participants/'
          '${Uri.encodeComponent(participantId)}/remove',
      expectedStatus: 204,
    );
  }

  Future<Map> finalization(String id) async =>
      _object(await _request('GET', '${_roomPath(id)}/finalization'));

  Future<Map> recoveredAnswer(String meetingId, String operationId) async {
    final result = _object(
      await _request(
        'GET',
        '${_roomPath(meetingId)}/copilot/recovered-answer/'
            '${Uri.encodeComponent(operationId)}',
      ),
    );

    if (result['operationId'] != operationId) {
      throw const FormatException('Recovered operation identity mismatch.');
    }

    final answer = result['answer'];

    if (answer != null && (answer is! Map || answer['text'] is! String)) {
      throw const FormatException('Invalid recovered Jarvis answer.');
    }

    return result;
  }

  void dispose() {
    _disposed = true;

    for (final token in _requests.toList()) {
      token.cancel('Meeting repository disposed.');
    }

    _requests.clear();
  }
}
