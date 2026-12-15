import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/knowledge_permission_policy.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:dio/dio.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';

import '../models/knowledge_source_model.dart';
import '../models/meeting_client_model.dart';

class MeetingNotesRepository {
  final ApiClient _api;

  CacheSessionGuard _authorize(bool allowed) {
    final scope = CacheScope.fromCurrentUser();
    if (!allowed || scope == null) throw StateError('Access restricted.');
    return CacheSessionGuard.capture(scope);
  }

  bool get _canReadAny => KnowledgeSourceKind.values.any(
    (kind) => KnowledgePermissionPolicy.canReadKind(
      kind,
      PermissionRuntime.instance.cubit.allows,
    ),
  );

  Options _options(CacheSessionGuard guard) => Options(
    extra: {'auth_generation': guard.generation, 'allow_retry': false},
  );

  MeetingNotesRepository({ApiClient? api}) : _api = api ?? ApiClient.instance;

  // ═══════════════════════════════════════════
  // Get Clients
  // ═══════════════════════════════════════════

  Future<List<MeetingClientModel>> getClients() async {
    final guard = _authorize(
      PermissionRuntime.instance.cubit.allows('Clients.Read'),
    );
    final response = await _api.get(
      ApiEndpoints.clients,
      options: _options(guard),
    );

    _ensureSuccess(response);
    guard.ensureValid();

    final data = response.data as List;

    return data
        .map(
          (item) => MeetingClientModel.fromJson(
            Map<String, dynamic>.from(item as Map),
          ),
        )
        .toList(growable: false);
  }

  // ═══════════════════════════════════════════
  // Get Knowledge Sources
  // ═══════════════════════════════════════════

  Future<List<KnowledgeSourceSummary>> getSources({
    String? clientId,
    String? projectId,
    int skip = 0,
    int take = 100,
  }) => getFilteredSources(
    clientId: clientId,
    projectId: projectId,
    skip: skip,
    take: take,
  );

  Future<List<KnowledgeSourceSummary>> getFilteredSources({
    String? clientId,
    String? projectId,
    KnowledgeSourceKind? kind,
    KnowledgeSourceStatus? status,
    KnowledgeMeetingMode? meetingMode,
    KnowledgeMeetingSourceType? meetingSourceType,
    DateTime? meetingFrom,
    DateTime? meetingTo,
    int skip = 0,
    int take = 100,
  }) async {
    final permissions = PermissionRuntime.instance.cubit;
    bool allowed(KnowledgeSourceKind value) => status == null
        ? KnowledgePermissionPolicy.canReadKind(value, permissions.allows)
        : KnowledgePermissionPolicy.has(
            value,
            status.isPublished ? 'ReadApproved' : 'ReadPending',
            permissions.allows,
          );
    final guard = _authorize(
      kind == null ? KnowledgeSourceKind.values.any(allowed) : allowed(kind),
    );
    final response = await _api.get(
      ApiEndpoints.knowledgeSources,
      options: _options(guard),
      queryParameters: {
        'clientId': ?clientId,
        'projectId': ?projectId,
        if (kind != null) 'kind': kind.value,
        if (status != null) 'status': status.value,
        if (meetingMode != null) 'meetingMode': meetingMode.value,
        if (meetingSourceType != null)
          'meetingSourceType': meetingSourceType.value,
        if (meetingFrom != null)
          'meetingFrom': meetingFrom.toUtc().toIso8601String(),
        if (meetingTo != null) 'meetingTo': meetingTo.toUtc().toIso8601String(),
        'skip': skip,
        'take': take,
      },
    );

    _ensureSuccess(response);
    guard.ensureValid();

    final data = response.data as List;

    return data
        .map(
          (item) => KnowledgeSourceSummary.fromJson(
            Map<String, dynamic>.from(item as Map),
          ),
        )
        .toList(growable: false);
  }

  // ═══════════════════════════════════════════
  // Get Meeting Notes Only
  // ═══════════════════════════════════════════

  Future<List<KnowledgeSourceSummary>> getMeetings({
    String? clientId,
    String? projectId,
  }) async {
    final pageGuard = _authorize(
      KnowledgePermissionPolicy.canReadKind(
        KnowledgeSourceKind.meetingNotes,
        PermissionRuntime.instance.cubit.allows,
      ),
    );
    final meetings = <KnowledgeSourceSummary>[];
    const pageSize = 100;
    var skip = 0;

    while (true) {
      pageGuard.ensureValid();
      final sources = await getFilteredSources(
        clientId: clientId,
        projectId: projectId,
        kind: KnowledgeSourceKind.meetingNotes,
        skip: skip,
        take: pageSize,
      );

      pageGuard.ensureValid();
      meetings.addAll(sources.where((source) => source.isMeeting));

      if (sources.length < pageSize) break;

      skip += sources.length;
    }

    return meetings;
  }

  // ═══════════════════════════════════════════
  // Create Meeting
  // ═══════════════════════════════════════════

  Future<List<KnowledgeSourceSummary>> getFilteredMeetings({
    String? clientId,
    String? projectId,
    required MeetingListFilters filters,
  }) async {
    if (!filters.isActive) {
      return getMeetings(clientId: clientId, projectId: projectId);
    }
    final pageGuard = _authorize(
      KnowledgePermissionPolicy.canReadKind(
        KnowledgeSourceKind.meetingNotes,
        PermissionRuntime.instance.cubit.allows,
      ),
    );
    final meetings = <KnowledgeSourceSummary>[];
    const pageSize = 100;
    var skip = 0;
    while (true) {
      pageGuard.ensureValid();
      final page = await getFilteredSources(
        clientId: clientId,
        projectId: projectId,
        kind: KnowledgeSourceKind.meetingNotes,
        status: filters.status,
        meetingMode: filters.mode,
        meetingSourceType: filters.sourceType,
        meetingFrom: filters.from,
        meetingTo: filters.toExclusive,
        skip: skip,
        take: pageSize,
      );
      pageGuard.ensureValid();
      meetings.addAll(page.where((item) => item.isMeeting));
      if (page.length < pageSize) break;
      skip += page.length;
    }
    return meetings;
  }

  Future<KnowledgeSourceSummary> addVersion(
    String id,
    AddKnowledgeVersionRequest request,
  ) async {
    final guard = _authorize(
      PermissionRuntime.instance.cubit.allows('Meetings.Edit') &&
          PermissionRuntime.instance.cubit.allows('Meetings.ReadPending'),
    );
    final response = await _api.post(
      ApiEndpoints.knowledgeSourceVersions(id),
      data: request.toJson(),
      options: _options(guard),
    );
    _ensureSuccess(response);
    guard.ensureValid();
    return KnowledgeSourceSummary.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  Future<KnowledgeSourceSummary> createMeeting(
    CreateKnowledgeSourceRequest request,
  ) async {
    final permissions = PermissionRuntime.instance.cubit;
    final guard = _authorize(
      KnowledgePermissionPolicy.canCreate(
        request.kind,
        permissions.allows,
        unlinked: request.projectId == null,
        isCompanyAdmin: permissions.state.isCompanyManager,
      ),
    );
    final response = await _api.post(
      ApiEndpoints.knowledgeSources,
      options: _options(guard),
      data: request.toJson(),
    );

    _ensureSuccess(response);
    guard.ensureValid();

    return KnowledgeSourceSummary.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  // ═══════════════════════════════════════════
  // Get Source Details
  // ═══════════════════════════════════════════

  Future<KnowledgeSourceDetails> getSourceDetails(
    String id, {
    int? version,
  }) async {
    final guard = _authorize(_canReadAny);
    final response = await _api.get(
      ApiEndpoints.knowledgeSourceById(id),
      options: _options(guard),
      queryParameters: {'version': ?version},
    );

    _ensureSuccess(response);
    guard.ensureValid();

    return KnowledgeSourceDetails.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  // ═══════════════════════════════════════════
  // Refresh Processing Status
  // ═══════════════════════════════════════════

  Future<KnowledgeSourceDetails> refreshStatus(String id) {
    return getSourceDetails(id);
  }

  // ═══════════════════════════════════════════
  // Retry Failed Extraction
  // ═══════════════════════════════════════════

  Future<void> retryExtraction({
    required String id,
    required int version,
  }) async {
    final guard = _authorize(
      PermissionRuntime.instance.cubit.allows('Meetings.Edit') &&
          PermissionRuntime.instance.cubit.allows('Meetings.ReadPending'),
    );
    final response = await _api.post(
      ApiEndpoints.knowledgeSourceRetry(id, version),
      options: _options(guard),
    );

    _ensureSuccess(response);
    guard.ensureValid();
  }

  // ═══════════════════════════════════════════
  // Delete Knowledge Source
  // ═══════════════════════════════════════════

  Future<void> deleteSource(String id) async {
    final guard = _authorize(
      PermissionRuntime.instance.cubit.allows('Meetings.Delete'),
    );
    final response = await _api.delete(
      ApiEndpoints.knowledgeSourceById(id),
      options: _options(guard),
    );

    _ensureSuccess(response);
    guard.ensureValid();
  }

  // ═══════════════════════════════════════════
  // Response Validation
  // ═══════════════════════════════════════════

  void _ensureSuccess(Response response) {
    final statusCode = response.statusCode;

    if (statusCode != null && statusCode >= 200 && statusCode < 300) {
      return;
    }

    throw DioException(
      requestOptions: response.requestOptions,
      response: response,
      type: DioExceptionType.badResponse,
      message: 'Request failed ($statusCode)',
    );
  }

  // ═══════════════════════════════════════════
  // Error Message
  // ═══════════════════════════════════════════

  static String getErrorMessage(Object error) {
    if (error is DioException) {
      final data = error.response?.data;

      if (data is Map) {
        final detail = data['detail'];
        final message = data['message'];
        final title = data['title'];

        if (detail is String && detail.isNotEmpty) {
          return detail;
        }

        if (message is String && message.isNotEmpty) {
          return message;
        }

        if (title is String && title.isNotEmpty) {
          return title;
        }
      }

      switch (error.response?.statusCode) {
        case 400:
          return 'Invalid meeting information.';
        case 401:
          return 'Your session has expired.';
        case 403:
          return 'You do not have permission.';
        case 404:
          return 'Knowledge source not found.';
        case 409:
          return 'The source has changed. Please refresh.';
        case 429:
          return 'Too many requests. Try again later.';
        case 500:
        case 502:
        case 503:
          return 'Server unavailable. Try again later.';
      }

      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return 'Connection timed out.';

        case DioExceptionType.connectionError:
          return 'Unable to connect to the server.';

        case DioExceptionType.cancel:
          return 'Request cancelled.';

        default:
          return error.message ?? 'Something went wrong.';
      }
    }

    if (error is FormatException || error is TypeError) {
      return 'Unexpected server response.';
    }

    return 'Something went wrong. Please try again.';
  }
}
