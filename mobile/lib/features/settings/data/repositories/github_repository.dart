import 'oauth_platform.dart';

import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:dio/dio.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';

class GitHubRepository {
  final ApiClient _apiClient;
  CacheSessionGuard _authorize(bool permitted) {
    final scope = CacheScope.fromCurrentUser();
    if (scope == null || !permitted) {
      throw StateError('Integration access is not permitted.');
    }
    return CacheSessionGuard.capture(scope);
  }

  bool _allows(String permission) =>
      PermissionRuntime.instance.cubit.allows(permission);

  GitHubRepository({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient.instance;

  Future<Response> startGitHubCompanyConnection({
    bool authorizeExisting = false,
  }) async {
    final guard = _authorize(_allows('GitHub.ManageCompanyConnection'));
    final response = await _apiClient.get(
      authorizeExisting
          ? ApiEndpoints.githubAuthorizeCompany
          : ApiEndpoints.githubConnect,
      queryParameters: {'platform': integrationOAuthPlatform},
      options: Options(extra: {'allow_retry': false}),
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> startGitHubEmployeeConnection() async {
    final guard = _authorize(_allows('GitHub.ConnectPersonal'));
    final response = await _apiClient.get(
      ApiEndpoints.githubConnectEmployee,
      queryParameters: {'platform': integrationOAuthPlatform},
      options: Options(extra: {'allow_retry': false}),
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> getEmployeeIdentity() async {
    final guard = _authorize(true);
    final response = await _apiClient.get(ApiEndpoints.myIntegrationIdentities);
    guard.ensureValid();
    return response;
  }

  Future<Response> getGitHubCompanyStatus() async {
    final guard = _authorize(_allows('GitHub.ManageCompanyConnection'));
    final response = await _apiClient.get(ApiEndpoints.githubCompany);
    guard.ensureValid();
    return response;
  }

  Future<Response> getGitHubEmployeeStatus() async {
    final guard = _authorize(true);
    final response = await _apiClient.get(ApiEndpoints.githubEmployee);
    guard.ensureValid();
    return response;
  }

  Future<Response> getGitHubPendingConnection(String completionId) async {
    final guard = _authorize(
      _allows('GitHub.ConnectPersonal') ||
          _allows('GitHub.ManageCompanyConnection'),
    );
    final response = await _apiClient.get(
      ApiEndpoints.githubPending,
      queryParameters: {'completionId': completionId},
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> completeGitHubConnection(
    String completionId,
    int? installationId,
  ) async {
    final guard = _authorize(
      _allows(
        installationId == null
            ? 'GitHub.ConnectPersonal'
            : 'GitHub.ManageCompanyConnection',
      ),
    );
    final response = await _apiClient.post(
      ApiEndpoints.githubComplete,
      options: Options(extra: {'allow_retry': false}),
      data: {'completionId': completionId, 'installationId': installationId},
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> disconnectGitHubCompany() async {
    final guard = _authorize(_allows('GitHub.ManageCompanyConnection'));
    final response = await _apiClient.delete(
      ApiEndpoints.githubCompany,
      options: Options(extra: {'allow_retry': false}),
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> disconnectGitHubEmployee() async {
    final guard = _authorize(true);
    final response = await _apiClient.delete(
      ApiEndpoints.githubEmployee,
      options: Options(extra: {'allow_retry': false}),
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> getGitHubRepositories() async {
    final guard = _authorize(_allows('GitHub.ManageBindings'));
    final response = await _apiClient.get(ApiEndpoints.githubRepositories);
    guard.ensureValid();
    return response;
  }

  // ═══════════════════════════════════════════
  // GitHub Project Integration
  // ═══════════════════════════════════════════

  Future<Response> getGitHubProjectStatus(String projectId) async {
    final guard = _authorize(_allows('GitHub.ReadActivity'));
    final response = await _apiClient.get(
      ApiEndpoints.githubProject(projectId),
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> mapGitHubRepository({
    required String projectId,
    required int repositoryId,
  }) async {
    final guard = _authorize(_allows('GitHub.ManageBindings'));
    final response = await _apiClient.put(
      ApiEndpoints.githubProjectRepository(projectId),
      options: Options(extra: {'allow_retry': false}),
      data: {'repositoryId': repositoryId},
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> unmapGitHubRepository(String projectId) async {
    final guard = _authorize(_allows('GitHub.ManageBindings'));
    final response = await _apiClient.delete(
      ApiEndpoints.githubProjectRepository(projectId),
      options: Options(extra: {'allow_retry': false}),
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> requestGitHubProjectSync(String projectId) async {
    final guard = _authorize(_allows('GitHub.Sync'));
    final response = await _apiClient.post(
      ApiEndpoints.githubProjectSync(projectId),
      options: Options(extra: {'allow_retry': false}),
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> getGitHubProjectActivity(
    String projectId, {
    String kind = 'commit',
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    final guard = _authorize(_allows('GitHub.ReadActivity'));
    final response = await _apiClient.get(
      ApiEndpoints.githubProjectActivity(projectId),
      queryParameters: {'kind': kind, 'offset': offset},
      cancelToken: cancelToken,
    );
    guard.ensureValid();
    return response;
  }
}
