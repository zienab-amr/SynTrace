import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'permission_cubit.dart';
import 'forbidden_refresh_throttle.dart';
import 'capture_prompt_lifecycle_policy.dart';

/// App-lifetime bridge to the existing session and lifecycle infrastructure.
class PermissionRuntime with WidgetsBindingObserver {
  PermissionRuntime._();
  static final instance = PermissionRuntime._();
  final cubit = PermissionCubit();
  bool _started = false;
  CacheScope? _scope;
  int? _generation;
  Timer? _pendingRefresh;
  final _refreshThrottle = ForbiddenRefreshThrottle();
  final _clock = Stopwatch()..start();
  final _captureLifecycle = CapturePromptLifecyclePolicy();

  Future<bool> requestCapturePermission(Future<bool> Function() request) async {
    final prompt = _captureLifecycle.begin();
    try {
      return await request();
    } finally {
      _captureLifecycle.end(prompt);
    }
  }

  void initialize() {
    if (_started) return;
    _started = true;
    CacheAuthorizationFence.instance.enable();
    CurrentUserService.instance.userNotifier.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    _sessionChanged();
  }

  void _sessionChanged() {
    final scope = CacheScope.fromCurrentUser();
    final session = CacheSession.instance;
    final generation = session.generation;
    if (scope == _scope && generation == _generation) return;
    _pendingRefresh?.cancel();
    _pendingRefresh = null;
    _refreshThrottle.reset();
    _captureLifecycle.reset();
    _scope = scope;
    _generation = generation;
    cubit.clear(signedOut: scope == null || session.isBlocked);
    if (scope != null && !session.isBlocked) unawaited(refresh());
  }

  Future<bool> ensureReady() async {
    if (cubit.state.snapshot != null) return true;
    await refresh();
    return cubit.state.snapshot != null;
  }

  Future<void> refresh() async {
    debugPrint("[PERMISSION-QA] refresh requested");
    if (!_started) return;
    final scope = CacheScope.fromCurrentUser();
    if (scope == null || CacheSession.instance.isBlocked) return;
    CacheSessionGuard guard;
    try {
      guard = CacheSessionGuard.capture(scope);
    } catch (_) {
      return;
    }
    // Role revisions do not encode project membership. An explicit access
    // revalidation must fence resource data even when the revision is unchanged.
    _pendingRefresh?.cancel();
    _pendingRefresh = null;
    await cubit.refresh(guard, revalidateResources: true);
  }

  /// A forbidden response is a refresh hint, not permission to replay a write.
  void onRefreshRequired(int requestGeneration) {
    if (!_started ||
        CacheSession.instance.isBlocked ||
        requestGeneration != CacheSession.instance.generation ||
        CacheScope.fromCurrentUser() == null) {
      return;
    }
    if (_pendingRefresh?.isActive == true ||
        !_refreshThrottle.accept(requestGeneration, _clock.elapsed)) {
      return;
    }
    // Revoke the usable snapshot immediately; coalesce bursts of forbidden responses.
    CacheAuthorizationFence.instance.suspend(revoke: true);
    debugPrint("[PERMISSION-QA] forbidden response triggered revoke");
    cubit.clear(signedOut: false);
    _pendingRefresh = Timer(const Duration(milliseconds: 250), () {
      _pendingRefresh = null;
      if (requestGeneration == CacheSession.instance.generation) {
        unawaited(refresh());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    debugPrint("[PERMISSION-QA] lifecycle=$state");
    final refreshRequired = _captureLifecycle.shouldRefresh(
      state,
      _clock.elapsed,
      verified: cubit.state.snapshot != null,
    );
    if (refreshRequired) {
      unawaited(refresh());
    } else if (state == AppLifecycleState.resumed) {
      debugPrint(
        '[PERMISSION-QA] capture dialog focus restored; existing fence retained',
      );
    }
  }
}
