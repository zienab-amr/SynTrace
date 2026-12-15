import 'package:dio/dio.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_operation_lock.dart';
import 'package:syntrace/core/cache/cache_service.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'permission_repository.dart';
import 'permission_state.dart';

class PermissionCubit extends Cubit<PermissionState> {
  PermissionCubit({PermissionRepository? repository})
    : _repository = repository ?? PermissionRepository(),
      super(const PermissionState.signedOut());

  final PermissionRepository _repository;
  final _fence = CacheAuthorizationFence.instance;
  CancelToken? _cancelToken;
  int _epoch = 0;
  int? _generation;
  Future<void>? _active;

  bool allows(String key) => state.allows(key);

  void clear({bool signedOut = true}) {
    _epoch++;
    _cancelToken?.cancel('Permission context invalidated');
    _cancelToken = null;
    _generation = null;
    _active = null;
    if (_fence.enabled) {
      if (signedOut) {
        _fence.reset();
      } else {
        _fence.suspend();
      }
    }
    if (!isClosed) {
      emit(
        signedOut
            ? const PermissionState.signedOut()
            : const PermissionState.loading(),
      );
    }
  }

  Future<void> refresh(
    CacheSessionGuard guard, {
    bool revalidateResources = false,
  }) {
    if (isClosed || !guard.isValid) return Future<void>.value();
    final current = _active;
    if (current != null && _generation == guard.generation) return current;
    // Rotate before publishing loading: existing resource guards must fail
    // immediately, including when the server returns the same role revision.
    if (revalidateResources && _fence.enabled) {
      _fence.suspend(revoke: true);
    }
    clear(signedOut: false);
    final attempt = _fence.begin(guard.scope, guard.generation);
    final requestGuard = CacheSessionGuard.capture(guard.scope);
    final epoch = _epoch;
    final token = CancelToken();
    _cancelToken = token;
    _generation = requestGuard.generation;
    final request = _load(requestGuard, token, epoch, attempt);
    _active = request;
    return request;
  }

  Future<void> _load(
    CacheSessionGuard guard,
    CancelToken token,
    int epoch,
    int attempt,
  ) async {
    // The data epoch may rotate during cleanup. Keep the original auth
    // generation and identity checks independent from that expected rotation.
    bool current() =>
        !isClosed &&
        epoch == _epoch &&
        !token.isCancelled &&
        _fence.isCurrent(attempt) &&
        CacheSession.instance.isValid(
          scope: guard.scope,
          generation: guard.generation,
        );
    try {
      final snapshot = await _repository.load(guard: guard, cancelToken: token);
      if (!current() || !guard.isValid) return;
      final purge = _fence.prepare(attempt, snapshot.revision);
      if (purge && CacheService.instance.isInitialized) {
        await CacheOperationLock.instance.run(() async {
          if (!current()) throw StateError('Authorization changed.');
          await CacheService.instance.repository.clearAccount(guard.scope);
          if (!current()) throw StateError('Authorization changed.');
        });
      }
      if (!current()) return;
      _fence.confirm(attempt, snapshot.revision);
      final verifiedGuard = CacheSessionGuard.capture(guard.scope);
      emit(PermissionState.ready(snapshot, verifiedGuard));
    } catch (_) {
      if (current()) emit(const PermissionState.unavailable());
    } finally {
      if (epoch == _epoch) {
        _active = null;
        _cancelToken = null;
      }
    }
  }

  @override
  Future<void> close() {
    _epoch++;
    _cancelToken?.cancel('Permission Cubit closed');
    if (_fence.enabled) _fence.reset();
    return super.close();
  }
}
