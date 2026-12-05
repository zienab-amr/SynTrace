import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/features/meetings/data/models/knowledge_source_model.dart';
import 'project_knowledge_policy.dart';
import 'manual_extraction_policy.dart';
import '../projects_repository.dart';
import '../models/project_api_model.dart';

class KnowledgePage {
  const KnowledgePage(this.items, this.rawCount);
  final List<KnowledgeSourceSummary> items;
  final int rawCount;

  static KnowledgePage fromItems(
    List<KnowledgeSourceSummary> items, {
    required String? projectId,
    required String clientId,
    required KnowledgeSourceKind kind,
    required bool Function(KnowledgeSourceSummary) allowed,
  }) {
    final visible = projectId == null
        ? items.where((item) => item.projectId == null).toList()
        : items;
    if (items.any((item) => item.clientId != clientId || item.kind != kind) ||
        visible.any((item) => item.projectId != projectId || !allowed(item))) {
      throw const FormatException('Unexpected knowledge scope.');
    }
    return KnowledgePage(List.unmodifiable(visible), items.length);
  }
}

class ProjectKnowledgeRepository {
  ProjectKnowledgeRepository({
    required this.projectId,
    required this.clientId,
    required this.kind,
    required this.access,
    ApiClient? api,
  }) : _api = api ?? ApiClient.instance;

  final String? projectId;
  final String clientId;
  final KnowledgeSourceKind kind;
  final PermissionState access;
  final ApiClient _api;
  final CancelToken _cancel = CancelToken();

  void dispose() => _cancel.cancel('Knowledge view closed');

  bool get isCurrent =>
      !_cancel.isCancelled &&
      identical(PermissionRuntime.instance.cubit.state, access) &&
      access.snapshot != null &&
      ProjectKnowledgePolicy.canRead(
        kind,
        access.allows,
        unlinked: projectId == null,
        isCompanyAdmin: access.isCompanyManager,
      );

  CacheSessionGuard _authorize([bool allowed = true]) {
    final scope = CacheScope.fromCurrentUser();
    if (!allowed || !isCurrent || scope == null) {
      throw StateError('Access restricted.');
    }
    return CacheSessionGuard.capture(scope);
  }

  Options _options(CacheSessionGuard guard) => Options(
    extra: {
      'auth_generation': guard.generation,
      'authorization_epoch': guard.authorizationEpoch,
      'allow_retry': false,
    },
  );

  void _check(Response response, CacheSessionGuard guard) {
    final code = response.statusCode ?? 0;
    if (code < 200 || code >= 300) {
      throw DioException(
        requestOptions: response.requestOptions,
        response: response,
        type: DioExceptionType.badResponse,
      );
    }
    guard.ensureValid();
    if (!isCurrent) throw StateError('Access changed.');
  }

  bool _allowed(KnowledgeSourceSummary source) =>
      ProjectKnowledgePolicy.canReadSource(
        source,
        projectId: projectId,
        clientId: clientId,
        kind: kind,
        allows: access.allows,
        isCompanyAdmin: access.isCompanyManager,
      );

  String _path(KnowledgeSourceSummary source) =>
      ApiEndpoints.knowledgeSourceById(Uri.encodeComponent(source.id));

  Future<KnowledgePage> list({
    int skip = 0,
    int take = 30,
    KnowledgeSourceStatus? status,
  }) async {
    final guard = _authorize();
    final response = await _api.get(
      ApiEndpoints.knowledgeSources,
      options: _options(guard),
      cancelToken: _cancel,
      queryParameters: {
        if (projectId != null) 'projectId': projectId,
        'clientId': clientId,
        'kind': kind.value,
        'skip': skip,
        'take': take,
        if (status != null) 'status': status.value,
      },
    );
    _check(response, guard);
    final items = (response.data as List)
        .map(
          (item) => KnowledgeSourceSummary.fromJson(
            Map<String, dynamic>.from(item as Map),
          ),
        )
        .toList();
    return KnowledgePage.fromItems(
      items,
      projectId: projectId,
      clientId: clientId,
      kind: kind,
      allowed: _allowed,
    );
  }

  Future<KnowledgeSourceDetails> read(KnowledgeSourceSummary source) async {
    final guard = _authorize(_allowed(source));
    final response = await _api.get(
      _path(source),
      options: _options(guard),
      cancelToken: _cancel,
      queryParameters: {'version': source.version},
    );
    _check(response, guard);
    final details = KnowledgeSourceDetails.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
    if (!_allowed(details.source) ||
        details.id != source.id ||
        details.source.version != source.version) {
      throw const FormatException('Unexpected knowledge version.');
    }
    return details;
  }

  Future<void> save({
    KnowledgeSourceSummary? previous,
    required String title,
    String? text,
    Uint8List? bytes,
    String? filename,
  }) async {
    final guard = _authorize(
      previous == null
          ? ProjectKnowledgePolicy.canCreate(
              kind,
              access.allows,
              unlinked: projectId == null,
              isCompanyAdmin: access.isCompanyManager,
            )
          : _allowed(previous) &&
                ProjectKnowledgePolicy.canEdit(
                  previous,
                  access.allows,
                  isCompanyAdmin: access.isCompanyManager,
                ),
    );
    final cleanTitle = title.trim();
    final cleanText = text?.trim();
    if (cleanTitle.isEmpty ||
        cleanTitle.length > 200 ||
        (bytes == null &&
            (cleanText == null ||
                cleanText.isEmpty ||
                cleanText.length > 256000)) ||
        (bytes != null &&
            (bytes.isEmpty ||
                bytes.length > 5 * 1024 * 1024 ||
                filename == null ||
                filename.length > 200 ||
                !RegExp(
                  r'\.(pdf|txt|md)$',
                  caseSensitive: false,
                ).hasMatch(filename)))) {
      throw const FormatException('Provide a title and valid source content.');
    }
    final data = <String, dynamic>{
      'title': cleanTitle,
      if (previous == null) ...{
        'clientId': clientId,
        if (projectId != null) 'projectId': projectId,
        'kind': kind.value,
      } else
        'expectedVersion': previous.version,
      if (bytes == null) 'text': cleanText,
    };
    final endpoint = previous == null
        ? ApiEndpoints.knowledgeSources
        : '${_path(previous)}/versions';
    final response = await _api.post(
      bytes == null ? endpoint : '$endpoint/upload',
      data: bytes == null
          ? data
          : FormData.fromMap({
              ...data,
              'file': MultipartFile.fromBytes(bytes, filename: filename),
            }),
      options: _options(guard),
      cancelToken: _cancel,
    );
    _check(response, guard);
  }

  Future<void> retry(KnowledgeSourceSummary source) async {
    final guard = _authorize(
      _allowed(source) &&
          source.canRetry &&
          ProjectKnowledgePolicy.canEdit(
            source,
            access.allows,
            isCompanyAdmin: access.isCompanyManager,
          ),
    );
    final response = await _api.post(
      '${_path(source)}/versions/${source.version}/retry',
      options: _options(guard),
      cancelToken: _cancel,
    );
    _check(response, guard);
  }

  Future<void> review(
    KnowledgeSourceDetails details,
    Map<String, bool> decisions, {
    required bool publish,
  }) async {
    final source = details.source;
    final guard = _authorize(
      _allowed(source) &&
          ProjectKnowledgePolicy.canReview(
            source,
            access.allows,
            isCompanyAdmin: access.isCompanyManager,
          ),
    );
    final body = ProjectKnowledgePolicy.reviewBody(
      details.evidence,
      decisions,
      publish: publish,
    );
    final response = await _api.post(
      '${_path(source)}/versions/${source.version}/review',
      data: body,
      options: _options(guard),
      cancelToken: _cancel,
    );
    _check(response, guard);
  }

  Future<List<ProjectApiModel>> linkTargets(
    KnowledgeSourceSummary source,
  ) async {
    final guard = _authorize(
      _allowed(source) &&
          projectId == null &&
          ProjectKnowledgePolicy.canLink(
            source,
            access.allows,
            isCompanyAdmin: access.isCompanyManager,
          ),
    );
    final projects = await ProjectsRepository().getProjects(
      cancelToken: _cancel,
    );
    guard.ensureValid();
    if (!isCurrent) throw StateError('Access changed.');
    return List.unmodifiable(projects.where((p) => p.clientId == clientId));
  }

  Future<void> link(
    KnowledgeSourceSummary source,
    ProjectApiModel target,
  ) async {
    final guard = _authorize(
      _allowed(source) &&
          projectId == null &&
          target.clientId == clientId &&
          target.id.isNotEmpty &&
          ProjectKnowledgePolicy.canLink(
            source,
            access.allows,
            isCompanyAdmin: access.isCompanyManager,
          ),
    );
    final response = await _api.put(
      '${_path(source)}/project',
      data: {'projectId': target.id},
      options: _options(guard),
      cancelToken: _cancel,
    );
    _check(response, guard);
  }

  Future<void> submitManual(
    KnowledgeSourceDetails details,
    List<ManualEvidenceInput> inputs, {
    String? transcript,
  }) async {
    final source = details.source;
    final guard = _authorize(
      _allowed(source) &&
          ManualExtractionPolicy.canSubmit(
            source,
            access.allows,
            isCompanyAdmin: access.isCompanyManager,
          ),
    );
    final body = ManualExtractionPolicy.body(
      details,
      inputs,
      transcript: transcript,
    );
    final response = await _api.post(
      '${_path(source)}/versions/${source.version}/extraction',
      data: body,
      options: _options(guard),
      cancelToken: _cancel,
    );
    _check(response, guard);
  }

  Future<void> withdraw(KnowledgeSourceSummary source) async {
    final guard = _authorize(
      _allowed(source) &&
          ProjectKnowledgePolicy.canWithdraw(
            source,
            access.allows,
            isCompanyAdmin: access.isCompanyManager,
          ),
    );
    final response = await _api.delete(
      _path(source),
      options: _options(guard),
      cancelToken: _cancel,
    );
    _check(response, guard);
  }
}

String knowledgeError(Object error) {
  if (error is DioException) {
    switch (error.response?.statusCode) {
      case 401:
      case 403:
        return 'Access could not be verified. Refresh your access.';
      case 404:
        return 'This source is no longer available. Return to the list and refresh.';
      case 409:
        return 'The source changed on the server. Return to the list and refresh before trying again.';
      case 400:
      case 413:
      case 415:
        return 'The server rejected the source content or request.';
    }
  }
  if (error is FormatException) return 'Invalid source content or response.';
  return 'Unable to complete this request. Refresh to check the server state before trying again.';
}

bool knowledgeAccessLost(Object error) =>
    error is DioException &&
    const [401, 403, 404].contains(error.response?.statusCode);
