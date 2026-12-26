import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:dio/dio.dart';

import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/features/projects/data/models/project_team_member.dart';

import 'models/project_api_model.dart';

class ProjectsRepository {
  final ApiClient _apiClient;

  ProjectsRepository({ApiClient? apiClient})
    : _apiClient = apiClient ?? ApiClient.instance;

  static const int _pageSize = 100;

  CacheSessionGuard _authorize(String permission, {int? generation}) {
    final scope = CacheScope.fromCurrentUser();
    if (scope == null || !PermissionRuntime.instance.cubit.allows(permission)) {
      throw StateError('Permission required: $permission');
    }
    final guard = CacheSessionGuard.capture(scope);
    if (generation != null && generation != guard.generation) {
      throw StateError('Session changed.');
    }
    return guard;
  }

  Options _options(CacheSessionGuard guard) => Options(
    extra: {'auth_generation': guard.generation, 'allow_retry': false},
  );

  // ═══════════════════════════════════════════
  // Get All Projects
  // ═══════════════════════════════════════════

  Future<List<ProjectApiModel>> getProjects({CancelToken? cancelToken}) async {
    final guard = _authorize('Projects.Read');
    final projects = <ProjectApiModel>[];
    var offset = 0;

    while (true) {
      guard.ensureValid();
      final response = await _apiClient.get(
        ApiEndpoints.projects,
        options: _options(guard),
        queryParameters: {'offset': offset},
        cancelToken: cancelToken,
      );

      _ensureSuccess(response);
      guard.ensureValid();

      final page = _asList(
        response.data,
      ).map((item) => ProjectApiModel.fromJson(_asMap(item))).toList();

      projects.addAll(page);

      if (page.length < _pageSize) {
        break;
      }

      offset += page.length;
    }

    return List.unmodifiable(projects);
  }

  // ═══════════════════════════════════════════
  // Get Project Details
  // ═══════════════════════════════════════════

  Future<ProjectApiModel> getProjectById(
    String projectId, {
    CancelToken? cancelToken,
    int? authGeneration,
  }) async {
    final guard = _authorize('Projects.Read', generation: authGeneration);
    final response = await _apiClient.get(
      ApiEndpoints.projectById(projectId),
      options: _options(guard),
      cancelToken: cancelToken,
    );

    _ensureSuccess(response);
    guard.ensureValid();

    final project = ProjectApiModel.fromJson(_asMap(response.data));

    if (project.id != projectId) {
      throw const FormatException('Project ID does not match the request.');
    }

    return project;
  }

  // ═══════════════════════════════════════════
  // Create Project
  // ═══════════════════════════════════════════

  Future<ProjectApiModel> createProject({
    required String clientId,
    required String name,
    String? description,
  }) async {
    final guard = _authorize('Projects.Create');
    final response = await _apiClient.post(
      ApiEndpoints.projects,
      options: _options(guard),
      data: {
        'clientId': clientId,
        'name': name.trim(),
        'description': description?.trim(),
      },
    );

    _ensureSuccess(response);
    guard.ensureValid();

    return ProjectApiModel.fromJson(_asMap(response.data));
  }

  // ═══════════════════════════════════════════
  // Update Project
  // ═══════════════════════════════════════════

  Future<void> updateProject({
    required String projectId,
    required String name,
    required ProjectApiStatus status,
    String? description,
    int? authGeneration,
  }) async {
    final guard = _authorize('Projects.Update', generation: authGeneration);
    final response = await _apiClient.put(
      ApiEndpoints.projectById(projectId),
      options: _options(guard),
      data: {
        'name': name.trim(),
        'description': description?.trim(),
        'status': status.apiValue,
      },
    );

    _ensureSuccess(response);
    guard.ensureValid();
  }

  // ═══════════════════════════════════════════
  // Jira Project Options
  // ═══════════════════════════════════════════

  Future<List<JiraProjectOption>> getJiraProjectOptions({
    CancelToken? cancelToken,
  }) async {
    final guard = _authorize('Jira.ManageProjectMapping');
    final options = <JiraProjectOption>[];
    var offset = 0;

    while (true) {
      guard.ensureValid();
      final response = await _apiClient.get(
        ApiEndpoints.projectJiraOptions,
        options: _options(guard),
        queryParameters: {'offset': offset},
        cancelToken: cancelToken,
      );

      _ensureSuccess(response);
      guard.ensureValid();

      final page = _asList(
        response.data,
      ).map((item) => JiraProjectOption.fromJson(_asMap(item))).toList();

      options.addAll(page);

      if (page.length < _pageSize) {
        break;
      }

      offset += page.length;
    }

    return List.unmodifiable(options);
  }

  // ═══════════════════════════════════════════
  // Map / Unmap Jira Project
  // ═══════════════════════════════════════════

  Future<void> mapJiraProject({
    required String projectId,
    required String? jiraProjectId,
  }) async {
    final guard = _authorize('Jira.ManageProjectMapping');
    final response = await _apiClient.put(
      ApiEndpoints.projectJira(projectId),
      options: _options(guard),
      data: {'jiraProjectId': jiraProjectId},
    );

    _ensureSuccess(response);
    guard.ensureValid();
  }

  // ═══════════════════════════════════════════
  // Add Project Member
  // ═══════════════════════════════════════════
  Future<List<ProjectTeamMember>> getProjectMembers(
    String projectId, {
    CancelToken? cancelToken,
  }) async {
    final guard = _authorize('Projects.Read');
    final response = await _apiClient.get(
      ApiEndpoints.projectMembers(projectId),
      options: _options(guard),
      cancelToken: cancelToken,
    );

    _ensureSuccess(response);
    guard.ensureValid();

    final members = _asList(
      response.data,
    ).map((item) => ProjectTeamMember.fromJson(_asMap(item))).toList();

    return List.unmodifiable(members);
  }

  Future<void> addProjectMember({
    required String projectId,
    required String employeeId,
    String role = 'Member',
  }) async {
    const allowedRoles = ['Member', 'ProductOwner', 'ProjectManager'];

    if (!allowedRoles.contains(role)) {
      throw ArgumentError('Invalid project member role.');
    }

    final guard = _authorize('Projects.ManageMembers');
    final response = await _apiClient.put(
      ApiEndpoints.projectMember(projectId, employeeId),
      options: _options(guard),
      queryParameters: {'role': role},
    );

    _ensureSuccess(response);
    guard.ensureValid();
  }

  // ═══════════════════════════════════════════
  // Remove Project Member
  // ═══════════════════════════════════════════

  Future<void> removeProjectMember({
    required String projectId,
    required String employeeId,
  }) async {
    final guard = _authorize('Projects.ManageMembers');
    final response = await _apiClient.delete(
      ApiEndpoints.projectMember(projectId, employeeId),
      options: _options(guard),
    );

    _ensureSuccess(response);
    guard.ensureValid();
  }

  // ═══════════════════════════════════════════
  // Response Helpers
  // ═══════════════════════════════════════════

  void _ensureSuccess(Response response) {
    final status = response.statusCode ?? 0;

    if (status >= 200 && status < 300) {
      return;
    }

    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      type: DioExceptionType.badResponse,
    );
  }

  Map<String, dynamic> _asMap(dynamic value) {
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }

    throw const FormatException('Expected a JSON object.');
  }

  List<dynamic> _asList(dynamic value) {
    if (value is List) {
      return value;
    }

    throw const FormatException('Expected a JSON array.');
  }
}
