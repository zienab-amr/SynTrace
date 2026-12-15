import 'jira_execution_recovery.dart';
import 'jira_execution_ledger.dart';
import 'jira_execution_step_request.dart';
import 'jira_prepared_execution.dart';
import 'jira_metadata_request.dart';
import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/models/api_problem_details.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';

import 'jira_write_request.dart';

class JiraWriteFailure implements Exception {
  const JiraWriteFailure(this.message, this.status);

  final String message;
  final int status;

  @override
  String toString() => message;
}

class JiraWriteRepository {
  static const base = '/integrations/jira/write';

  Future<Map<String, dynamic>> check(
    JiraWriteRequest request,
    CancelToken token,
  ) async {
    final result = await _post(
      '$base/check',
      request,
      request.authorizationJson(),
      token,
    );

    if (result['authorized'] != true || result['executionEnabled'] != false) {
      throw const FormatException('Unexpected authorization response.');
    }

    return result;
  }

  Future<Map<String, dynamic>> preview(
    JiraWriteRequest request,
    CancelToken token,
  ) async {
    final result = await _post(
      '$base/preview',
      request,
      request.toJson(),
      token,
    );

    if (result['contractVersion'] != 1 ||
        result['executionEnabled'] != false ||
        !const {'preview', 'clarification'}.contains(result['status'])) {
      throw const FormatException('Unexpected preview response.');
    }

    return result;
  }

  Future<JiraExecutionLedger> stageExecution({
    required String previewId,
    required int confirmedRevision,
    required JiraWriteRequest request,
    required CancelToken token,
  }) async {
    if (confirmedRevision < 2 || confirmedRevision > 21) {
      throw const FormatException('A valid confirmed revision is required.');
    }

    final response = await _persistentRequest(
      previewId: previewId,
      request: request,
      token: token,
      method: 'POST',
      suffix: '/execution/stage',
      body: {'expectedRevision': confirmedRevision},
    );

    final ledger = JiraExecutionLedger.fromJson(
      response,
      expectedPreviewId: previewId,
      expectedProjectId: request.projectId,
      expectedRevision: confirmedRevision,
    );

    if (!ledger.isStaged) {
      throw const FormatException('Execution staging was not confirmed.');
    }

    return ledger;
  }

  Future<JiraExecutionLedger> readExecution({
    required String previewId,
    required int confirmedRevision,
    required JiraWriteRequest request,
    required CancelToken token,
  }) async {
    if (confirmedRevision < 2 || confirmedRevision > 21) {
      throw const FormatException('A valid confirmed revision is required.');
    }

    final response = await _persistentRequest(
      previewId: previewId,
      request: request,
      token: token,
      method: 'GET',
      suffix: '/execution',
    );

    return JiraExecutionLedger.fromJson(
      response,
      expectedPreviewId: previewId,
      expectedProjectId: request.projectId,
      expectedRevision: confirmedRevision,
    );
  }

  Future<JiraExecutionLedger> executeStep({
    required JiraExecutionLedger ledger,
    required int stepIndex,
    required JiraWriteRequest request,
    required CancelToken token,
  }) async {
    if (!ledger.executionEnabled ||
        ledger.historicalOnly ||
        !ledger.isStaged ||
        ledger.projectId != request.projectId ||
        stepIndex < 0 ||
        stepIndex >= ledger.steps.length ||
        ledger.steps[stepIndex].state != 'pending' ||
        ledger.planFingerprint == null) {
      throw const FormatException('This Jira execution step is not eligible.');
    }

    final stepRequest = JiraExecutionStepRequest(
      expectedRevision: ledger.revision,
      stepIndex: stepIndex,
      planFingerprint: ledger.planFingerprint!,
    );
    final response = await _persistentRequest(
      previewId: ledger.previewId,
      request: request,
      token: token,
      method: 'POST',
      suffix: '/execution/steps/$stepIndex/execute',
      body: stepRequest.toJson(),
    );

    return JiraExecutionLedger.fromJson(
      response,
      expectedPreviewId: ledger.previewId,
      expectedProjectId: ledger.projectId,
      expectedRevision: ledger.revision,
    );
  }

  Future<JiraExecutionRecovery> recoverExecution({
    required JiraExecutionLedger ledger,
    required int stepIndex,
    required JiraWriteRequest request,
    required CancelToken token,
    bool rearmNotSent = false,
    bool explicitlyConfirmed = false,
  }) async {
    if (!ledger.isStaged ||
        ledger.projectId != request.projectId ||
        ledger.revision < 2 ||
        ledger.revision > 21 ||
        stepIndex < 0 ||
        stepIndex >= ledger.steps.length) {
      throw const FormatException('Invalid recovery scope.');
    }

    final entry = ledger.steps[stepIndex];

    if (rearmNotSent) {
      if (!explicitlyConfirmed ||
          ledger.historicalOnly ||
          entry.state != 'notSent' ||
          ledger.steps
              .take(stepIndex)
              .any((item) => item.state != 'succeeded') ||
          ledger.steps
              .skip(stepIndex + 1)
              .any((item) => item.state != 'pending')) {
        throw const FormatException(
          'Only explicitly confirmed, definitely unsent steps may be rearmed.',
        );
      }
    } else if (!explicitlyConfirmed ||
        (!entry.recoveryEligible && entry.state != 'unknown')) {
      throw const FormatException(
        'Explicit recovery of an eligible attempt is required.',
      );
    }

    final response = await _persistentRequest(
      previewId: ledger.previewId,
      request: request,
      token: token,
      method: 'POST',
      suffix: '/execution/steps/$stepIndex/recover',
      body: {'expectedRevision': ledger.revision, 'rearmNotSent': rearmNotSent},
    );

    return JiraExecutionRecovery.fromJson(
      response,
      expectedPreviewId: ledger.previewId,
      expectedRevision: ledger.revision,
      expectedStepIndex: stepIndex,
    );
  }

  Future<JiraPreparedExecution> prepareExecution({
    required String previewId,
    required int confirmedRevision,
    required JiraWriteRequest request,
    required CancelToken token,
  }) async {
    if (confirmedRevision < 2 || confirmedRevision > 21) {
      throw const FormatException('A valid confirmed revision is required.');
    }

    final response = await _persistentRequest(
      previewId: previewId,
      request: request,
      token: token,
      method: 'POST',
      suffix: '/execution/prepare',
      body: {'expectedRevision': confirmedRevision},
    );

    return JiraPreparedExecution.fromJson(
      response,
      expectedPreviewId: previewId,
      expectedProjectId: request.projectId,
      expectedRevision: confirmedRevision,
    );
  }

  Future<Map<String, dynamic>> resolveMetadata({
    required String previewId,
    required JiraMetadataRequest metadata,
    required JiraWriteRequest request,
    required CancelToken token,
  }) async {
    return _persistentRequest(
      previewId: previewId,
      request: request,
      token: token,
      method: 'POST',
      suffix: '/metadata',
      body: metadata.toJson(),
    );
  }

  Future<Map<String, dynamic>> confirmPreview({
    required String previewId,
    required JiraConfirmationRequest confirmation,
    required JiraWriteRequest request,
    required CancelToken token,
  }) async {
    return _persistentRequest(
      previewId: previewId,
      request: request,
      token: token,
      method: 'POST',
      suffix: '/confirm',
      body: confirmation.toJson(),
    );
  }

  Future<Map<String, dynamic>> reloadPreview({
    required String previewId,
    required JiraWriteRequest request,
    required CancelToken token,
  }) async {
    return _persistentRequest(
      previewId: previewId,
      request: request,
      token: token,
      method: 'GET',
    );
  }

  Future<Map<String, dynamic>> revisePreview({
    required String previewId,
    required int expectedRevision,
    required String instruction,
    required JiraWriteRequest request,
    required CancelToken token,
  }) async {
    final text = instruction.trim();

    if (expectedRevision < 1 ||
        expectedRevision >= 20 ||
        text.isEmpty ||
        text.length > 2000) {
      throw const FormatException('Invalid preview revision request.');
    }

    return _persistentRequest(
      previewId: previewId,
      request: request,
      token: token,
      method: 'POST',
      suffix: '/revise',
      body: {'expectedRevision': expectedRevision, 'instruction': text},
    );
  }

  Future<void> discardPreview({
    required String previewId,
    required int expectedRevision,
    required JiraWriteRequest request,
    required CancelToken token,
  }) async {
    await _persistentRequest(
      previewId: previewId,
      request: request,
      token: token,
      method: 'POST',
      suffix: '/discard',
      body: {'expectedRevision': expectedRevision},
      expectedStatus: 204,
    );
  }

  Future<Map<String, dynamic>> _persistentRequest({
    required String previewId,
    required JiraWriteRequest request,
    required CancelToken token,
    required String method,
    String suffix = '',
    Map<String, dynamic>? body,
    int expectedStatus = 200,
  }) async {
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(previewId)) {
      throw const FormatException('Invalid preview identifier.');
    }

    final permissions = PermissionRuntime.instance.cubit;
    final access = permissions.state;
    final scope = CacheScope.fromCurrentUser();

    if (scope == null ||
        access.snapshot == null ||
        !JiraWritePolicy.canProposePlan(request.actions, access.allows)) {
      throw const JiraWriteFailure('Jira preview access is restricted.', 403);
    }

    final guard = CacheSessionGuard.capture(scope);

    void verify() {
      guard.ensureValid();

      if (token.isCancelled ||
          !identical(access, permissions.state) ||
          !JiraWritePolicy.canProposePlan(
            request.actions,
            permissions.allows,
          )) {
        throw const JiraWriteFailure('Workspace access changed.', 403);
      }
    }

    verify();

    final path = '$base/preview/${Uri.encodeComponent(previewId)}$suffix';

    final options = Options(
      method: method,
      extra: {'auth_generation': guard.generation, 'allow_retry': false},
      receiveTimeout: const Duration(seconds: 190),
    );

    Response<dynamic> response;

    try {
      response = await ApiClient.instance.dio.request(
        path,
        data: body,
        options: options,
        cancelToken: token,
      );
    } on DioException catch (error) {
      verify();

      if (error.response == null) {
        throw const JiraWriteFailure(
          'Request outcome is unknown. Reload before retrying.',
          0,
        );
      }

      response = error.response!;
    }

    verify();

    final status = response.statusCode ?? 0;

    if (status != expectedStatus) {
      final problem = ApiProblemDetails.fromBody(
        response.data,
        status: status,
        traceHeader: response.headers.value('X-SynTrace-Trace-Id'),
      );

      throw JiraWriteFailure(problem.message, status);
    }

    if (status == 204) return {};

    if (response.data is! Map) {
      throw const FormatException('Invalid preview response.');
    }

    final result = Map<String, dynamic>.from(response.data as Map);

    final recoveryPath = RegExp(
      r'^/execution/steps/([0-9]+)/recover$',
    ).firstMatch(suffix);

    if (recoveryPath != null) {
      JiraExecutionRecovery.fromJson(
        result,
        expectedPreviewId: previewId,
        expectedRevision: body!['expectedRevision'] as int,
        expectedStepIndex: int.parse(recoveryPath.group(1)!),
      );

      return result;
    }

    final isExecutionResponse = suffix.startsWith('/execution');
    if (result['contractVersion'] != 1 ||
        result['executionEnabled'] is! bool ||
        (!isExecutionResponse && result['executionEnabled'] != false) ||
        result['projectId'] != request.projectId ||
        result['previewId'] != previewId) {
      throw const FormatException('Unexpected preview scope.');
    }

    if (suffix == '/execution' ||
        suffix == '/execution/stage' ||
        RegExp(r'^/execution/steps/[0-9]+/execute
      if (result['state'] != 'prepared' ||
          result['revision'] != body?['expectedRevision'] ||
          result['executed'] != false ||
          result['executionState'] != 'notStarted') {
        throw const FormatException(
          'Unexpected execution preparation response.',
        );
      }

      return result;
    }

    if (suffix == '/metadata') {
      if (result['persisted'] != false ||
          result['revision'] != body?['expectedRevision'] ||
          !const {
            'needsInput',
            'readyForConfirmation',
          }.contains(result['state'])) {
        throw const FormatException('Invalid metadata response.');
      }
    } else if (suffix == '/confirm' || result['status'] == 'confirmed') {
      if (result['status'] != 'confirmed' ||
          result['persisted'] != true ||
          result['executed'] != false ||
          result['executionState'] != 'notStarted') {
        throw const FormatException('Unexpected confirmation response.');
      }
    } else if (result['persisted'] != true ||
        !const {'preview', 'clarification'}.contains(result['status'])) {
      throw const FormatException('Unexpected persistent preview response.');
    }

    return result;
  }

  Future<Map<String, dynamic>> _post(
    String path,
    JiraWriteRequest request,
    Map<String, dynamic> body,
    CancelToken token,
  ) async {
    final permissions = PermissionRuntime.instance.cubit;
    final access = permissions.state;
    final scope = CacheScope.fromCurrentUser();

    if (scope == null ||
        !JiraWritePolicy.canProposePlan(request.actions, access.allows)) {
      throw const JiraWriteFailure('Jira write access is restricted.', 403);
    }

    final guard = CacheSessionGuard.capture(scope);

    void verify() {
      guard.ensureValid();

      if (token.isCancelled ||
          !identical(access, permissions.state) ||
          !JiraWritePolicy.canProposePlan(
            request.actions,
            permissions.allows,
          )) {
        throw const JiraWriteFailure('Workspace access changed.', 403);
      }
    }

    verify();

    Response<dynamic> response;

    try {
      response = await ApiClient.instance.post(
        path,
        data: body,
        cancelToken: token,
        options: Options(
          extra: {'allow_retry': false, 'auth_generation': guard.generation},
          receiveTimeout: const Duration(seconds: 190),
        ),
      );
    } on DioException catch (error) {
      verify();

      if (error.response == null) {
        throw const JiraWriteFailure(
          'Request could not be confirmed. Refresh before retrying.',
          0,
        );
      }

      response = error.response!;
    }

    verify();

    final status = response.statusCode ?? 0;

    if (status != 200) {
      final problem = ApiProblemDetails.fromBody(
        response.data,
        status: status,
        traceHeader: response.headers.value('X-SynTrace-Trace-Id'),
      );

      throw JiraWriteFailure(problem.message, status);
    }

    if (response.data is! Map) {
      throw const FormatException('Invalid Jira response.');
    }

    final result = Map<String, dynamic>.from(response.data as Map);

    if (result['projectId'] != request.projectId) {
      throw const FormatException('Unexpected project scope.');
    }

    return result;
  }
}
).hasMatch(suffix)) {
      // Typed ledger parsing validates every step and aggregate outcome.
      return result;
    }

    if (suffix == '/execution/prepare') {
      if (result['state'] != 'prepared' ||
          result['revision'] != body?['expectedRevision'] ||
          result['executed'] != false ||
          result['executionState'] != 'notStarted') {
        throw const FormatException(
          'Unexpected execution preparation response.',
        );
      }

      return result;
    }

    if (suffix == '/metadata') {
      if (result['persisted'] != false ||
          result['revision'] != body?['expectedRevision'] ||
          !const {
            'needsInput',
            'readyForConfirmation',
          }.contains(result['state'])) {
        throw const FormatException('Invalid metadata response.');
      }
    } else if (suffix == '/confirm' || result['status'] == 'confirmed') {
      if (result['status'] != 'confirmed' ||
          result['persisted'] != true ||
          result['executed'] != false ||
          result['executionState'] != 'notStarted') {
        throw const FormatException('Unexpected confirmation response.');
      }
    } else if (result['persisted'] != true ||
        !const {'preview', 'clarification'}.contains(result['status'])) {
      throw const FormatException('Unexpected persistent preview response.');
    }

    return result;
  }

  Future<Map<String, dynamic>> _post(
    String path,
    JiraWriteRequest request,
    Map<String, dynamic> body,
    CancelToken token,
  ) async {
    final permissions = PermissionRuntime.instance.cubit;
    final access = permissions.state;
    final scope = CacheScope.fromCurrentUser();

    if (scope == null ||
        !JiraWritePolicy.canProposePlan(request.actions, access.allows)) {
      throw const JiraWriteFailure('Jira write access is restricted.', 403);
    }

    final guard = CacheSessionGuard.capture(scope);

    void verify() {
      guard.ensureValid();

      if (token.isCancelled ||
          !identical(access, permissions.state) ||
          !JiraWritePolicy.canProposePlan(
            request.actions,
            permissions.allows,
          )) {
        throw const JiraWriteFailure('Workspace access changed.', 403);
      }
    }

    verify();

    Response<dynamic> response;

    try {
      response = await ApiClient.instance.post(
        path,
        data: body,
        cancelToken: token,
        options: Options(
          extra: {'allow_retry': false, 'auth_generation': guard.generation},
          receiveTimeout: const Duration(seconds: 190),
        ),
      );
    } on DioException catch (error) {
      verify();

      if (error.response == null) {
        throw const JiraWriteFailure(
          'Request could not be confirmed. Refresh before retrying.',
          0,
        );
      }

      response = error.response!;
    }

    verify();

    final status = response.statusCode ?? 0;

    if (status != 200) {
      final problem = ApiProblemDetails.fromBody(
        response.data,
        status: status,
        traceHeader: response.headers.value('X-SynTrace-Trace-Id'),
      );

      throw JiraWriteFailure(problem.message, status);
    }

    if (response.data is! Map) {
      throw const FormatException('Invalid Jira response.');
    }

    final result = Map<String, dynamic>.from(response.data as Map);

    if (result['projectId'] != request.projectId) {
      throw const FormatException('Unexpected project scope.');
    }

    return result;
  }
}
).hasMatch(suffix)) {
      // Typed ledger parsing validates every step and aggregate outcome.
      return result;
    }

    if (suffix == '/execution/prepare') {
      if (result['state'] != 'prepared' ||
          result['revision'] != body?['expectedRevision'] ||
          result['executed'] != false ||
          result['executionState'] != 'notStarted') {
        throw const FormatException(
          'Unexpected execution preparation response.',
        );
      }

      return result;
    }

    if (suffix == '/metadata') {
      if (result['persisted'] != false ||
          result['revision'] != body?['expectedRevision'] ||
          !const {
            'needsInput',
            'readyForConfirmation',
          }.contains(result['state'])) {
        throw const FormatException('Invalid metadata response.');
      }
    } else if (suffix == '/confirm' || result['status'] == 'confirmed') {
      if (result['status'] != 'confirmed' ||
          result['persisted'] != true ||
          result['executed'] != false ||
          result['executionState'] != 'notStarted') {
        throw const FormatException('Unexpected confirmation response.');
      }
    } else if (result['persisted'] != true ||
        !const {'preview', 'clarification'}.contains(result['status'])) {
      throw const FormatException('Unexpected persistent preview response.');
    }

    return result;
  }

  Future<Map<String, dynamic>> _post(
    String path,
    JiraWriteRequest request,
    Map<String, dynamic> body,
    CancelToken token,
  ) async {
    final permissions = PermissionRuntime.instance.cubit;
    final access = permissions.state;
    final scope = CacheScope.fromCurrentUser();

    if (scope == null ||
        !JiraWritePolicy.canProposePlan(request.actions, access.allows)) {
      throw const JiraWriteFailure('Jira write access is restricted.', 403);
    }

    final guard = CacheSessionGuard.capture(scope);

    void verify() {
      guard.ensureValid();

      if (token.isCancelled ||
          !identical(access, permissions.state) ||
          !JiraWritePolicy.canProposePlan(
            request.actions,
            permissions.allows,
          )) {
        throw const JiraWriteFailure('Workspace access changed.', 403);
      }
    }

    verify();

    Response<dynamic> response;

    try {
      response = await ApiClient.instance.post(
        path,
        data: body,
        cancelToken: token,
        options: Options(
          extra: {'allow_retry': false, 'auth_generation': guard.generation},
          receiveTimeout: const Duration(seconds: 190),
        ),
      );
    } on DioException catch (error) {
      verify();

      if (error.response == null) {
        throw const JiraWriteFailure(
          'Request could not be confirmed. Refresh before retrying.',
          0,
        );
      }

      response = error.response!;
    }

    verify();

    final status = response.statusCode ?? 0;

    if (status != 200) {
      final problem = ApiProblemDetails.fromBody(
        response.data,
        status: status,
        traceHeader: response.headers.value('X-SynTrace-Trace-Id'),
      );

      throw JiraWriteFailure(problem.message, status);
    }

    if (response.data is! Map) {
      throw const FormatException('Invalid Jira response.');
    }

    final result = Map<String, dynamic>.from(response.data as Map);

    if (result['projectId'] != request.projectId) {
      throw const FormatException('Unexpected project scope.');
    }

    return result;
  }
}
).hasMatch(suffix)) {
      // Typed ledger parsing validates every step and aggregate outcome.
      return result;
    }

    if (suffix == '/execution/prepare') {
      if (result['state'] != 'prepared' ||
          result['revision'] != body?['expectedRevision'] ||
          result['executed'] != false ||
          result['executionState'] != 'notStarted') {
        throw const FormatException(
          'Unexpected execution preparation response.',
        );
      }

      return result;
    }

    if (suffix == '/metadata') {
      if (result['persisted'] != false ||
          result['revision'] != body?['expectedRevision'] ||
          !const {
            'needsInput',
            'readyForConfirmation',
          }.contains(result['state'])) {
        throw const FormatException('Invalid metadata response.');
      }
    } else if (suffix == '/confirm' || result['status'] == 'confirmed') {
      if (result['status'] != 'confirmed' ||
          result['persisted'] != true ||
          result['executed'] != false ||
          result['executionState'] != 'notStarted') {
        throw const FormatException('Unexpected confirmation response.');
      }
    } else if (result['persisted'] != true ||
        !const {'preview', 'clarification'}.contains(result['status'])) {
      throw const FormatException('Unexpected persistent preview response.');
    }

    return result;
  }

  Future<Map<String, dynamic>> _post(
    String path,
    JiraWriteRequest request,
    Map<String, dynamic> body,
    CancelToken token,
  ) async {
    final permissions = PermissionRuntime.instance.cubit;
    final access = permissions.state;
    final scope = CacheScope.fromCurrentUser();

    if (scope == null ||
        !JiraWritePolicy.canProposePlan(request.actions, access.allows)) {
      throw const JiraWriteFailure('Jira write access is restricted.', 403);
    }

    final guard = CacheSessionGuard.capture(scope);

    void verify() {
      guard.ensureValid();

      if (token.isCancelled ||
          !identical(access, permissions.state) ||
          !JiraWritePolicy.canProposePlan(
            request.actions,
            permissions.allows,
          )) {
        throw const JiraWriteFailure('Workspace access changed.', 403);
      }
    }

    verify();

    Response<dynamic> response;

    try {
      response = await ApiClient.instance.post(
        path,
        data: body,
        cancelToken: token,
        options: Options(
          extra: {'allow_retry': false, 'auth_generation': guard.generation},
          receiveTimeout: const Duration(seconds: 190),
        ),
      );
    } on DioException catch (error) {
      verify();

      if (error.response == null) {
        throw const JiraWriteFailure(
          'Request could not be confirmed. Refresh before retrying.',
          0,
        );
      }

      response = error.response!;
    }

    verify();

    final status = response.statusCode ?? 0;

    if (status != 200) {
      final problem = ApiProblemDetails.fromBody(
        response.data,
        status: status,
        traceHeader: response.headers.value('X-SynTrace-Trace-Id'),
      );

      throw JiraWriteFailure(problem.message, status);
    }

    if (response.data is! Map) {
      throw const FormatException('Invalid Jira response.');
    }

    final result = Map<String, dynamic>.from(response.data as Map);

    if (result['projectId'] != request.projectId) {
      throw const FormatException('Unexpected project scope.');
    }

    return result;
  }
}
