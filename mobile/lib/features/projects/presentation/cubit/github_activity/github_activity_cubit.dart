import 'package:dio/dio.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/settings/data/models/github_model.dart';
import 'package:syntrace/features/settings/data/repositories/github_repository.dart';

import '../../../data/github_activity_repository.dart';
import '../../../data/models/github_activity_model.dart';

import 'github_activity_state.dart';

class GitHubActivityCubit extends Cubit<GitHubActivityState> {
  final GitHubActivityRepository _repository;
  final GitHubRepository _statusRepository;
  final _session = CurrentUserService.instance;
  CacheSessionGuard? _guard;
  GitHubProjectStatus? _verifiedStatus;
  bool _checkingAccess = false;
  bool get _sessionValid => _guard?.isValid == true;
  bool _active = true;

  final String projectId;
  final GitHubActivityKind kind;

  CancelToken? _cancelToken;

  GitHubActivityCubit({
    required this.projectId,
    required this.kind,
    GitHubActivityRepository? repository,
    GitHubRepository? statusRepository,
  }) : _repository = repository ?? GitHubActivityRepository(),
       _statusRepository = statusRepository ?? GitHubRepository(),
       super(const GitHubActivityState()) {
    final scope = CacheScope.fromCurrentUser();
    if (scope != null) {
      try {
        _guard = CacheSessionGuard.capture(scope);
      } catch (_) {
        // Do not start a request on behalf of a stale route.
      }
    }
    _session.userNotifier.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    if (!_sessionValid) clearActivity();
  }

  void pauseAccessChecks() {
    _active = false;
    clearActivity();
  }

  Future<void> resumeAccessChecks() async {
    if (isClosed || _active) return;
    _active = true;
    await loadActivity();
  }

  Future<GitHubProjectStatus> _readProjectStatus() async {
    final response = await _statusRepository.getGitHubProjectStatus(projectId);
    final code = response.statusCode ?? 0;
    if (code < 200 || code >= 300) {
      throw DioException(
        requestOptions: response.requestOptions,
        response: response,
        type: DioExceptionType.badResponse,
      );
    }
    final status = GitHubProjectStatus.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
    if (status.projectId != projectId) {
      throw const FormatException('Unexpected project status.');
    }
    return status;
  }

  void _hideUnavailable() {
    _verifiedStatus = null;
    emit(
      const GitHubActivityState(
        status: GitHubActivityStatus.unavailable,
        errorMessage: 'Repository activity is no longer available.',
      ),
    );
  }

  /// Check the authoritative binding without fetching every activity page.
  /// A new binding, branch, name or sync revision invalidates old activity.
  Future<void> verifyAccess() async {
    if (isClosed ||
        !_sessionValid ||
        !_active ||
        _checkingAccess ||
        state.isBusy ||
        state.status != GitHubActivityStatus.success) {
      return;
    }
    final source = state.source;
    final previous = _verifiedStatus;
    if (source == null || previous == null) return;
    final token = _createRequest();
    _checkingAccess = true;
    try {
      final status = await _readProjectStatus();
      if (!_isCurrentRequest(token)) return;
      if (!status.canReadActivity) {
        _hideUnavailable();
      } else if (!status.matchesActivitySource(source) ||
          !status.hasSameActivityRevision(previous)) {
        await loadActivity();
      }
    } catch (error) {
      if (_isCurrentRequest(token)) _handleError(error);
    } finally {
      _checkingAccess = false;
    }
  }

  // Initial Loading

  Future<void> loadActivity() async {
    if (isClosed || !_active) return;
    if (!_sessionValid) {
      emit(
        const GitHubActivityState(
          status: GitHubActivityStatus.forbidden,
          errorMessage: 'Your session is unavailable.',
        ),
      );
      return;
    }
    _verifiedStatus = null;

    final token = _createRequest();

    emit(const GitHubActivityState(status: GitHubActivityStatus.loading));

    await _fetchFirstPage(token);
  }

  // Refresh

  Future<void> refresh() async {
    if (isClosed || !_sessionValid || !_active) return;

    if (state.status != GitHubActivityStatus.success) {
      await loadActivity();
      return;
    }

    final token = _createRequest();

    emit(
      state.copyWith(
        isRefreshing: true,
        isLoadingMore: false,
        clearError: true,
        clearPaginationError: true,
      ),
    );

    await _fetchFirstPage(token);
  }

  // Fetch First Page

  Future<void> _fetchFirstPage(CancelToken token) async {
    try {
      final page = await _repository.getActivity(
        projectId: projectId,
        kind: kind,
        offset: 0,
        cancelToken: token,
      );

      if (!_isCurrentRequest(token)) return;

      final status = await _readProjectStatus();
      if (!_isCurrentRequest(token)) return;
      if (!status.matchesActivitySource(page.source)) {
        _hideUnavailable();
        return;
      }
      _verifiedStatus = status;
      final ids = <String>{};
      final items = page.items.where((item) => ids.add(item.id));
      emit(
        GitHubActivityState(
          status: GitHubActivityStatus.success,
          items: List.unmodifiable(items),
          source: page.source,
          nextOffset: (page.nextOffset ?? 0) > 0 ? page.nextOffset : null,
        ),
      );
    } catch (error) {
      if (!_isCurrentRequest(token)) return;

      _handleError(error);
    }
  }

  // Pagination

  Future<void> loadMore() async {
    if (isClosed || !_sessionValid || !_active || !state.canLoadMore) return;

    final offset = state.nextOffset;
    final previousSource = state.source;

    if (offset == null || previousSource == null) {
      return;
    }

    final token = _createRequest();

    emit(state.copyWith(isLoadingMore: true, clearPaginationError: true));

    try {
      final page = await _repository.getActivity(
        projectId: projectId,
        kind: kind,
        offset: offset,
        cancelToken: token,
      );

      if (!_isCurrentRequest(token)) return;

      // Recheck access before appending data from a possibly revoked binding.
      GitHubProjectStatus status;
      try {
        status = await _readProjectStatus();
      } catch (error) {
        if (_isCurrentRequest(token)) _handleError(error);
        return;
      }
      if (!_isCurrentRequest(token)) return;
      if (!status.matchesActivitySource(page.source)) {
        _hideUnavailable();
        return;
      }
      final previousStatus = _verifiedStatus;
      if (previousStatus == null ||
          !status.hasSameActivityRevision(previousStatus)) {
        await loadActivity();
        return;
      }
      final sourceChanged =
          previousSource.bindingId != page.source.bindingId ||
          previousSource.repositoryId != page.source.repositoryId ||
          previousSource.completedVersion != page.source.completedVersion;

      if (sourceChanged) {
        await loadActivity();
        return;
      }

      final existingIds = state.items.map((item) => item.id).toSet();

      final newItems = page.items
          .where((item) => existingIds.add(item.id))
          .toList();

      final nextOffset = page.nextOffset;
      final hasNext = nextOffset != null && nextOffset > offset;
      emit(
        state.copyWith(
          status: GitHubActivityStatus.success,
          items: List.unmodifiable([...state.items, ...newItems]),
          source: page.source,
          nextOffset: hasNext ? nextOffset : null,
          clearNextOffset: !hasNext,
          isLoadingMore: false,
          clearPaginationError: true,
        ),
      );
    } catch (error) {
      if (!_isCurrentRequest(token)) return;

      _handleError(error, isPagination: true);
    }
  }

  // Retry

  Future<void> retry() async {
    if (isClosed) return;

    if (state.paginationError != null && state.hasMore) {
      await loadMore();
      return;
    }

    await loadActivity();
  }

  // Clear Activity

  void clearActivity() {
    if (isClosed) return;

    _cancelToken?.cancel();
    _cancelToken = null;
    _verifiedStatus = null;

    emit(const GitHubActivityState());
  }

  // Request Management

  CancelToken _createRequest() {
    _cancelToken?.cancel();

    final token = CancelToken();

    _cancelToken = token;

    return token;
  }

  bool _isCurrentRequest(CancelToken token) {
    return !isClosed &&
        _sessionValid &&
        _active &&
        !token.isCancelled &&
        identical(_cancelToken, token);
  }

  // Error Handling

  void _handleError(Object error, {bool isPagination = false}) {
    if (isClosed) return;

    if (error is DioException && CancelToken.isCancel(error)) {
      return;
    }

    final statusCode = error is DioException
        ? error.response?.statusCode
        : null;

    final message = _getErrorMessage(error);

    // Clear sensitive data when access is lost.

    if (statusCode == 401 || statusCode == 403) {
      emit(
        GitHubActivityState(
          status: GitHubActivityStatus.forbidden,
          errorMessage: message,
        ),
      );

      return;
    }

    // Project or repository is unavailable.

    if (statusCode == 404 || statusCode == 409 || statusCode == 410) {
      emit(
        GitHubActivityState(
          status: GitHubActivityStatus.unavailable,
          errorMessage: message,
        ),
      );

      return;
    }

    // Keep previously verified pages only on an ordinary pagination error.

    if (isPagination) {
      emit(state.copyWith(isLoadingMore: false, paginationError: message));

      return;
    }

    // Clear old data if refresh cannot verify access.

    emit(
      GitHubActivityState(
        status: GitHubActivityStatus.failure,
        errorMessage: message,
      ),
    );
  }

  String _getErrorMessage(Object error) {
    if (error is DioException) {
      switch (error.response?.statusCode) {
        case 400:
          return 'Invalid GitHub activity request.';

        case 401:
          return 'Your session has expired.';

        case 403:
          return 'You do not have permission to '
              'view this GitHub activity.';

        case 404:
          return 'This project or its GitHub '
              'repository is unavailable.';

        case 409:
          return 'The GitHub repository is not '
              'currently available.';

        case 429:
          return 'Too many requests. '
              'Please try again later.';

        case 503:
          return 'The GitHub service is '
              'temporarily unavailable.';
      }

      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.sendTimeout:
          return 'The request timed out. '
              'Please try again.';

        case DioExceptionType.connectionError:
          return 'Unable to connect to the server.';

        default:
          break;
      }
    }

    if (error is FormatException || error is TypeError) {
      return 'Invalid GitHub activity data '
          'received from the server.';
    }

    return 'Unable to load GitHub activity. '
        'Please try again.';
  }

  @override
  Future<void> close() {
    _session.userNotifier.removeListener(_onSessionChanged);
    _guard = null;
    _verifiedStatus = null;
    _cancelToken?.cancel();
    _cancelToken = null;

    return super.close();
  }
}
