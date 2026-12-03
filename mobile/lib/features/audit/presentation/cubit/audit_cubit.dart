import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import '../../data/audit_entry.dart';
import '../../data/audit_repository.dart';

enum AuditStatus { idle, loading, ready, restricted, failure }

class AuditState {
  final AuditStatus status;
  final List<AuditEntry> items;
  final int? nextBeforeId;
  final bool loadingMore;
  final String? error;
  const AuditState({
    this.status = AuditStatus.idle,
    this.items = const [],
    this.nextBeforeId,
    this.loadingMore = false,
    this.error,
  });
}

class AuditCubit extends Cubit<AuditState> {
  AuditCubit({AuditRepository? repository, PermissionCubit? permissions})
    : _permissions = permissions ?? PermissionRuntime.instance.cubit,
      _repository = repository ?? AuditRepository(permissions: permissions),
      super(const AuditState()) {
    _subscription = _permissions.stream.listen((_) => _invalidate());
    CurrentUserService.instance.userNotifier.addListener(_invalidate);
  }
  final PermissionCubit _permissions;
  final AuditRepository _repository;
  late final StreamSubscription<PermissionState> _subscription;
  CancelToken? _token;
  PermissionState? _access;
  CacheSessionGuard? _guard;

  bool get canRead => _permissions.state.allows('Audit.Read');
  void _invalidate() {
    _token?.cancel('Audit authorization changed');
    _token = null;
    _guard = null;
    _access = null;
    if (!isClosed) emit(const AuditState(status: AuditStatus.restricted));
  }

  Future<void> refresh() => _load(more: false);
  Future<void> loadMore() => _load(more: true);

  Future<void> _load({required bool more}) async {
    if (isClosed || _token != null) return;
    final access = _permissions.state;
    final scope = CacheScope.fromCurrentUser();
    final snapshot = access.snapshot;
    if (!access.allows('Audit.Read') ||
        scope == null ||
        snapshot == null ||
        !snapshot.belongsTo(
          companyId: scope.tenantId,
          employeeId: scope.userId,
        )) {
      _invalidate();
      return;
    }
    if (more &&
        (state.status != AuditStatus.ready ||
            state.nextBeforeId == null ||
            !identical(_access, access) ||
            _guard?.isValid != true)) {
      return;
    }
    late final CacheSessionGuard guard;
    try {
      guard = CacheSessionGuard.capture(scope);
    } catch (_) {
      _invalidate();
      return;
    }
    final token = CancelToken();
    _token = token;
    _access = access;
    _guard = guard;
    final prior = more ? state.items : const <AuditEntry>[];
    final beforeId = more ? state.nextBeforeId : null;
    bool current() =>
        !isClosed &&
        identical(_token, token) &&
        !token.isCancelled &&
        guard.isValid &&
        identical(_permissions.state, access) &&
        access.allows('Audit.Read');
    emit(
      AuditState(
        status: more ? AuditStatus.ready : AuditStatus.loading,
        items: prior,
        nextBeforeId: beforeId,
        loadingMore: more,
      ),
    );
    try {
      final page = await _repository.load(
        guard: guard,
        access: access,
        cancelToken: token,
        beforeId: beforeId,
      );
      if (!current()) return;
      emit(
        AuditState(
          status: AuditStatus.ready,
          items: List.unmodifiable([...prior, ...page.items]),
          nextBeforeId: page.nextBeforeId,
        ),
      );
    } catch (error) {
      if (!current()) return;
      final code = error is DioException ? error.response?.statusCode : null;
      if (code == 401 || code == 403 || code == 404) {
        _invalidate();
        return;
      }
      emit(
        AuditState(
          status: more ? AuditStatus.ready : AuditStatus.failure,
          items: prior,
          nextBeforeId: beforeId,
          error: 'Unable to load audit records. Try again.',
        ),
      );
    } finally {
      if (identical(_token, token)) {
        _token = null;
        if (!isClosed &&
            (!guard.isValid || !identical(_permissions.state, access))) {
          _invalidate();
        }
      }
    }
  }

  @override
  Future<void> close() async {
    CurrentUserService.instance.userNotifier.removeListener(_invalidate);
    _token?.cancel('Audit closed');
    _token = null;
    await _subscription.cancel();
    await super.close();
  }
}
