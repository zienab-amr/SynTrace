import 'oauth_platform.dart';

import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:dio/dio.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';

class JiraRepository {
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

  JiraRepository({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient.instance;

  Future<Response> checkJiraStatus() async {
    final guard = _authorize(_allows('Jira.Sync'));
    final response = await _apiClient.get(ApiEndpoints.jiraSyncStatus);
    guard.ensureValid();
    return response;
  }

  Future<Response> getEmployeeIdentity() async {
    final guard = _authorize(true);
    final response = await _apiClient.get(ApiEndpoints.myIntegrationIdentities);
    guard.ensureValid();
    return response;
  }

  Future<Response> connectJira({bool employee = false}) async {
    final guard = _authorize(
      _allows(
        employee ? 'Jira.ConnectPersonal' : 'Jira.ManageCompanyConnection',
      ),
    );
    final response = await _apiClient.get(
      employee ? ApiEndpoints.jiraConnectEmployee : ApiEndpoints.jiraConnect,
      queryParameters: {'platform': integrationOAuthPlatform},
      options: Options(
        extra: {'allow_retry': false},
        followRedirects: false,
        validateStatus: (status) => status != null && status < 400,
      ),
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> disconnectJira() async {
    final guard = _authorize(_allows('Jira.ManageCompanyConnection'));
    final response = await _apiClient.delete(
      ApiEndpoints.jiraDisconnect,
      options: Options(extra: {'allow_retry': false}),
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> disconnectEmployeeJira() async {
    final guard = _authorize(true);
    final response = await _apiClient.delete(
      ApiEndpoints.jiraDisconnectEmployee,
      options: Options(extra: {'allow_retry': false}),
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> fetchJiraPendingSites(String pendingId) async {
    final guard = _authorize(_allows('Jira.ManageCompanyConnection'));
    final response = await _apiClient.get(
      ApiEndpoints.jiraPendingSites,
      queryParameters: {'pendingId': pendingId},
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> completeJiraConnection(
    String pendingId,
    String cloudId,
  ) async {
    final guard = _authorize(_allows('Jira.ManageCompanyConnection'));
    final response = await _apiClient.post(
      ApiEndpoints.jiraCompleteConnection,
      options: Options(extra: {'allow_retry': false}),
      data: {'pendingId': pendingId, 'cloudId': cloudId},
    );
    guard.ensureValid();
    return response;
  }

  Future<Response> startJiraSync({bool reregisterWebhook = false}) async {
    final guard = _authorize(_allows('Jira.Sync'));
    final response = await _apiClient.post(
      ApiEndpoints.jiraSync,
      queryParameters: {'reregisterWebhook': reregisterWebhook},
      options: Options(extra: {'allow_retry': false}),
    );
    guard.ensureValid();
    return response;
  }
}
