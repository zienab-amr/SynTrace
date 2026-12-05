import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/models/api_problem_details.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';

/// The organization wizard state is owned by the backend, not the device.
class OrganizationOnboarding {
  const OrganizationOnboarding({
    required this.companyId,
    required this.organizationName,
    required this.status,
    required this.isFinished,
    required this.currentStep,
    required this.totalSteps,
    required this.revision,
    required this.steps,
    this.industry,
    this.teamSize,
  });

  final String companyId, organizationName, status, revision;
  final bool isFinished;
  final int currentStep, totalSteps;
  final String? industry, teamSize;
  final Map<String, bool> steps;

  static const stepKeys = [
    'organizationRegistered',
    'teamCreated',
    'projectCreated',
    'jiraConnected',
    'githubConnected',
  ];

  factory OrganizationOnboarding.fromJson(Map<dynamic, dynamic> json) {
    final companyId = json['companyId'];
    final organizationName = json['organizationName'];
    final status = json['status'];
    final finished = json['isFinished'];
    final currentStep = json['currentStep'];
    final totalSteps = json['totalSteps'];
    final revision = json['revision'];
    final steps = json['steps'];
    final industry = json['industry'];
    final teamSize = json['teamSize'];
    if (companyId is! String ||
        companyId.trim().isEmpty ||
        organizationName is! String ||
        status is! String ||
        !const {
          'notStarted',
          'inProgress',
          'completed',
          'dismissed',
        }.contains(status) ||
        finished is! bool ||
        finished != (status == 'completed' || status == 'dismissed') ||
        currentStep is! int ||
        currentStep < 0 ||
        currentStep >= 5 ||
        totalSteps != 5 ||
        revision is! String ||
        revision.trim().isEmpty ||
        revision.length > 32 ||
        steps is! Map ||
        stepKeys.any((key) => steps[key] is! bool) ||
        (industry != null && industry is! String) ||
        (teamSize != null && teamSize is! String)) {
      throw const FormatException('Invalid organization onboarding response.');
    }
    return OrganizationOnboarding(
      companyId: companyId,
      organizationName: organizationName,
      status: status,
      isFinished: finished,
      currentStep: currentStep,
      totalSteps: 5,
      revision: revision,
      steps: Map.unmodifiable({
        for (final key in stepKeys) key: steps[key] as bool,
      }),
      industry: industry as String?,
      teamSize: teamSize as String?,
    );
  }
}

class OnboardingFailure implements Exception {
  const OnboardingFailure(this.message, {this.status, this.traceId});
  final String message;
  final int? status;
  final String? traceId;
  String get displayMessage =>
      traceId == null ? message : '$message\nReference: $traceId';
}

abstract interface class OnboardingGateway {
  bool get isCurrent;
  Future<OrganizationOnboarding> load();
  Future<OrganizationOnboarding> saveProgress({
    required String revision,
    required int currentStep,
    String? industry,
    String? teamSize,
  });
  Future<OrganizationOnboarding> finish({
    required String revision,
    required String status,
  });
}

class OnboardingService implements OnboardingGateway {
  OnboardingService();

  static const permission = 'Onboarding.Manage';
  static const _path = '/onboarding';
  final _scope = CacheScope.fromCurrentUser();
  final _generation = CacheSession.instance.generation;
  CacheSessionGuard? _guard;

  bool get _sessionCurrent {
    final scope = _scope;
    return scope != null &&
        CacheSession.instance.isValid(scope: scope, generation: _generation);
  }

  @override
  bool get isCurrent =>
      _sessionCurrent &&
      _guard?.isValid == true &&
      PermissionRuntime.instance.cubit.allows(permission);

  void _requireAccess() {
    if (!isCurrent) {
      throw const OnboardingFailure(
        'Workspace setup access changed. Reload to continue.',
      );
    }
  }

  Future<OrganizationOnboarding> _request(
    String path, {
    Map<String, dynamic>? data,
  }) async {
    _requireAccess();
    final guard = _guard!;
    final api = ApiClient.instance;
    final options = Options(
      extra: {
        'auth_generation': guard.generation,
        'authorization_epoch': guard.authorizationEpoch,
        'allow_retry': false,
      },
    );
    final cancelToken = CancelToken();
    Response<dynamic> response;
    try {
      response = data == null
          ? await api.get(path, options: options, cancelToken: cancelToken)
          : await api.put(
              path,
              data: data,
              options: options,
              cancelToken: cancelToken,
            );
    } on DioException catch (error) {
      guard.ensureValid();
      if (!identical(_guard, guard)) {
        throw const OnboardingFailure(
          'Workspace setup changed. Reload to continue.',
        );
      }
      _requireAccess();
      final failed = error.response;
      if (failed == null) {
        throw const OnboardingFailure(
          'Unable to confirm workspace setup. Reload before retrying.',
        );
      }
      response = failed;
    }
    guard.ensureValid();
    if (!identical(_guard, guard)) {
      throw const OnboardingFailure(
        'Workspace setup changed. Reload to continue.',
      );
    }
    _requireAccess();
    final status = response.statusCode ?? 0;
    if (status != 200) {
      final problem = ApiProblemDetails.fromBody(
        response.data,
        status: status,
        traceHeader: response.headers.value('X-SynTrace-Trace-Id'),
      );
      throw OnboardingFailure(
        problem.message,
        status: status,
        traceId: problem.traceId,
      );
    }
    if (response.data is! Map) {
      throw const FormatException('Invalid onboarding response.');
    }
    final result = OrganizationOnboarding.fromJson(response.data as Map);
    if (result.companyId != guard.scope.tenantId) {
      throw const OnboardingFailure(
        'Workspace identity could not be verified.',
      );
    }
    return result;
  }

  @override
  Future<OrganizationOnboarding> load() async {
    if (!_sessionCurrent ||
        !PermissionRuntime.instance.cubit.allows(permission)) {
      throw const OnboardingFailure('Workspace setup access is restricted.');
    }
    _guard = CacheSessionGuard.capture(_scope!);
    return _request(_path);
  }

  @override
  Future<OrganizationOnboarding> saveProgress({
    required String revision,
    required int currentStep,
    String? industry,
    String? teamSize,
  }) => _request(
    '$_path/progress',
    data: {
      'revision': revision,
      'currentStep': currentStep,
      'industry': industry,
      'teamSize': teamSize,
    },
  );

  @override
  Future<OrganizationOnboarding> finish({
    required String revision,
    required String status,
  }) {
    if (!const {'completed', 'dismissed'}.contains(status)) {
      throw ArgumentError.value(status, 'status');
    }
    return _request(
      '$_path/status',
      data: {'revision': revision, 'status': status},
    );
  }
}
