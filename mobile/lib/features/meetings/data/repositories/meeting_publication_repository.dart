import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';

import '../models/meeting_publication_models.dart';
import 'meeting_web_trial.dart';

class MeetingPublicationRepository {
  MeetingPublicationRepository({ApiClient? api})
    : _api = api ?? ApiClient.instance;
  final ApiClient _api;

  // Opt in per build. SQL permissions and the server's project gate still apply.
  static const executionReleaseApproved = bool.fromEnvironment(
    'ENABLE_MEETING_JIRA_EXECUTION',
  );

  static const webTrial = kIsWeb && executionReleaseApproved;
  final _trial = webTrial
      ? MeetingWebTrial(
          const String.fromEnvironment('MEETING_WEB_TRIAL_REQUEST'),
        )
      : null;

  String _operatorRequest(String meeting, String draft, int revision) {
    final scope = CacheScope.fromCurrentUser();
    if (scope == null) return '';
    return meetingPublicationRequestId(
      tenantId: scope.tenantId,
      userId: scope.userId,
      meetingId: meeting,
      draftId: draft,
      revision: revision,
    );
  }

  bool canStagePlan(MeetingPublicationPreparation plan) =>
      _trial?.permits(
        plan,
        _operatorRequest(
          plan.meetingId,
          plan.draftId,
          plan.request.expectedRevision,
        ),
      ) ??
      true;

  bool canSendPlan(MeetingPublicationStatus status) =>
      executionReleaseApproved &&
      (_trial?.canSend(
            status,
            _operatorRequest(status.meetingId, status.draftId, status.revision),
          ) ??
          true);

  static bool canAccess(bool Function(String) allows) =>
      allows('Meetings.ReadApproved') && allows('Meetings.PublishJiraTasks');

  String _path(String meetingId, String draftId) =>
      '/meetings/${Uri.encodeComponent(publicationIdentifier(meetingId))}/drafts/${Uri.encodeComponent(publicationIdentifier(draftId))}';

  Future<Map<String, dynamic>?> _request(
    String path,
    CancelToken token, {
    Map<String, dynamic>? body,
    bool allowNotFound = false,
  }) async {
    final runtime = PermissionRuntime.instance.cubit;
    final access = runtime.state;
    final scope = CacheScope.fromCurrentUser();
    if (scope == null || !canAccess(access.allows)) {
      throw StateError('Publication access restricted.');
    }
    final guard = CacheSessionGuard.capture(scope);
    void verify() {
      guard.ensureValid();
      if (token.isCancelled ||
          !identical(access, runtime.state) ||
          !canAccess(runtime.allows)) {
        throw StateError('Publication access changed.');
      }
    }

    verify();
    final options = Options(
      receiveTimeout: const Duration(seconds: 190),
      extra: {'auth_generation': guard.generation, 'allow_retry': false},
    );
    Response response;
    try {
      response = body == null
          ? await _api.get(path, options: options, cancelToken: token)
          : await _api.post(
              path,
              data: body,
              options: options,
              cancelToken: token,
            );
    } on DioException catch (e) {
      verify();
      if (allowNotFound && e.response?.statusCode == 404) return null;
      rethrow;
    }
    verify();
    if (allowNotFound && response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw DioException.badResponse(
        statusCode: response.statusCode ?? 500,
        requestOptions: response.requestOptions,
        response: response,
      );
    }
    return publicationObject(response.data);
  }

  Future<MeetingPublicationStatus?> read(
    String meetingId,
    String draftId,
    CancelToken token,
  ) async {
    final data = await _request(
      '${_path(meetingId, draftId)}/publication',
      token,
      allowNotFound: true,
    );
    return data == null
        ? null
        : MeetingPublicationStatus.fromJson(
            data,
            meetingId: meetingId,
            draftId: draftId,
          );
  }

  Future<Map<String, dynamic>> reloadMeeting(
    String meetingId,
    String projectKey,
    CancelToken token,
  ) async {
    final data = (await _request(
      '/meetings/${Uri.encodeComponent(publicationIdentifier(meetingId))}',
      token,
    ))!;
    if (data['sourceId'] != meetingId || data['projectKey'] != projectKey) {
      throw const FormatException('Unexpected meeting response scope.');
    }
    return data;
  }

  Future<MeetingPublicationPreparation> prepare(
    String meetingId,
    String draftId,
    MeetingPublicationRequest request,
    CancelToken token,
  ) async {
    if (request.payloadFingerprint != null) {
      throw StateError('Prepare without a stale fingerprint.');
    }
    final data = (await _request(
      '${_path(meetingId, draftId)}/publish/prepare',
      token,
      body: request.toJson(),
    ))!;
    return MeetingPublicationPreparation.fromJson(
      data,
      meetingId: meetingId,
      draftId: draftId,
      request: request,
    );
  }

  Future<MeetingPublicationStatus> stage(
    MeetingPublicationPreparation prepared,
    CancelToken token,
  ) async {
    if (!canStagePlan(prepared)) {
      throw StateError('Outside the approved web trial.');
    }
    final request = prepared.stageRequest();
    final data = (await _request(
      '${_path(prepared.meetingId, prepared.draftId)}/publish/stage',
      token,
      body: request.toJson(),
    ))!;
    final result = MeetingPublicationStatus.fromJson(
      data,
      meetingId: prepared.meetingId,
      draftId: prepared.draftId,
    );
    if (!result.matches(request) ||
        result.steps.length != prepared.subtasks.length + 1) {
      throw const FormatException(
        'Staged plan does not match preparation. Reload status.',
      );
    }
    _trial?.remember(
      prepared,
      _operatorRequest(
        prepared.meetingId,
        prepared.draftId,
        prepared.request.expectedRevision,
      ),
      result,
    );
    return result;
  }

  Future<MeetingPublicationStatus> execute(
    MeetingPublicationStatus ledger,
    int index,
    CancelToken token, {
    required bool explicitlyConfirmed,
  }) async {
    if (!canSendPlan(ledger) ||
        !explicitlyConfirmed ||
        !ledger.canExecute(index)) {
      throw StateError('This publication step cannot be sent.');
    }
    _trial?.consume();
    final result = (await _request(
      '${_path(ledger.meetingId, ledger.draftId)}/publication/steps/$index/execute',
      token,
      body: ledger.identityJson(),
    ))!;
    final updated = MeetingPublicationStatus.fromJson(
      result,
      meetingId: ledger.meetingId,
      draftId: ledger.draftId,
    );
    if (!ledger.samePlan(updated) ||
        ledger.steps.length != updated.steps.length ||
        updated.steps[index].state == 'pending' ||
        ledger.steps
            .take(index)
            .any(
              (step) =>
                  updated.steps[step.index].state != 'succeeded' ||
                  updated.steps[step.index].resultIssueKey !=
                      step.resultIssueKey,
            )) {
      throw const FormatException('Unconfirmed publication result.');
    }
    return updated;
  }

  Future<({String observation, MeetingPublicationStatus publication})> recover(
    MeetingPublicationStatus ledger,
    int index,
    CancelToken token, {
    required bool explicitlyConfirmed,
    bool rearmNotSent = false,
  }) async {
    if (!explicitlyConfirmed ||
        !ledger.canRecover(index, rearm: rearmNotSent)) {
      throw StateError('Explicit recovery of an eligible step is required.');
    }
    final result = (await _request(
      '${_path(ledger.meetingId, ledger.draftId)}/publication/steps/$index/recover',
      token,
      body: {...ledger.identityJson(), 'rearmNotSent': rearmNotSent},
    ))!;
    final observation = result['observation'];
    if (observation is! String ||
        observation.trim().isEmpty ||
        observation.length > 100) {
      throw const FormatException('Invalid recovery observation.');
    }
    final updated = MeetingPublicationStatus.fromJson(
      publicationObject(result['publication']),
      meetingId: ledger.meetingId,
      draftId: ledger.draftId,
    );
    if (!ledger.samePlan(updated)) {
      throw const FormatException('Recovery plan changed.');
    }
    return (observation: observation, publication: updated);
  }

  Future<MeetingPublicationStatus> complete(
    MeetingPublicationStatus ledger,
    CancelToken token, {
    required bool explicitlyConfirmed,
  }) async {
    if (!explicitlyConfirmed || !ledger.completionPending) {
      throw StateError(
        'Only an unsynced, successfully published ledger can be completed.',
      );
    }
    final data = (await _request(
      '${_path(ledger.meetingId, ledger.draftId)}/publication/complete',
      token,
      body: ledger.identityJson(),
    ))!;
    final updated = MeetingPublicationStatus.fromJson(
      data,
      meetingId: ledger.meetingId,
      draftId: ledger.draftId,
    );
    if (!ledger.samePlan(updated) || !updated.published || !updated.synced) {
      throw const FormatException(
        'Completion acknowledgement could not be verified.',
      );
    }
    return updated;
  }
}
