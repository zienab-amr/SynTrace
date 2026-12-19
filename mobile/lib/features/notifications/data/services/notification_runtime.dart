import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/realtime/notification_retry_gate.dart';
import 'package:syntrace/core/realtime/signalr_client.dart';
import 'package:syntrace/core/realtime/signalr_config.dart';
import 'package:syntrace/core/realtime/signalr_connection_state.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/services/secure_storage_service.dart';
import 'package:syntrace/core/network/services/token_refresh_service.dart';

import '../notification_repository.dart';

/// Hints contain no notification content. Always refetch through the API.
class NotificationRuntime with WidgetsBindingObserver {
  NotificationRuntime._();
  static final instance = NotificationRuntime._();

  final _repository = NotificationRepository();
  final _changes = StreamController<void>.broadcast();
  final _seenAccessEvents = <String>{};
  Stream<void> get changes => _changes.stream;

  SignalRClient? _client;
  StreamSubscription<SignalRConnectionState>? _connectionStates;
  int? _generation;
  int? _epoch;
  bool _initialized = false;
  bool _reconciling = false;
  bool _reconcileAgain = false;
  bool _fetching = false;
  bool _fetchAgain = false;
  Timer? _retry;
  final NotificationRetryGate _retryGate = NotificationRetryGate();

  bool get _allowed =>
      !CacheSession.instance.isBlocked &&
      CurrentUserService.instance.user != null &&
      PermissionRuntime.instance.cubit.allows('Notifications.Read');

  void initialize() {
    if (_initialized) return;
    _initialized = true;
    CurrentUserService.instance.userNotifier.addListener(_schedule);
    PermissionRuntime.instance.cubit.stream.listen((_) => _schedule());
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  void _schedule() {
    _reconcileAgain = true;
    if (!_reconciling) unawaited(_reconcile());
  }

  Future<void> _reconcile() async {
    _reconciling = true;
    try {
      while (_reconcileAgain) {
        _reconcileAgain = false;
        final generation = CacheSession.instance.generation;
        final epoch = CacheAuthorizationFence.instance.epoch;
        final sessionChanged = _generation != generation;
        final epochChanged = _epoch != epoch;
        if (sessionChanged) {
          _seenAccessEvents.clear();
          _retryGate.reset();
          _generation = generation;
        }
        if (!_allowed || epochChanged) {
          _retry?.cancel();
          _retry = null;
          _retryGate.reset();
          final old = _client;
          _client = null;
          await _connectionStates?.cancel();
          _connectionStates = null;
          try {
            await old?.dispose();
          } catch (_) {
            /* Session is invalid. */
          }
          _epoch = epoch;
        }
        if (!_allowed ||
            generation != CacheSession.instance.generation ||
            epoch != CacheAuthorizationFence.instance.epoch) {
          continue;
        }
        if (_client == null) {
          final client = SignalRClient(
            url: SignalRConfig.notificationsUrl,
          );
          _client = client;
          client.on('notificationsChanged', (_) {
            if (identical(_client, client) && client.isConnected) {
              _requestFetch();
            }
          });
          _connectionStates = client.states.listen((state) {
            if (!identical(_client, client)) return;
            if (state == SignalRConnectionState.connected) {
              _retry?.cancel();
              _retry = null;
              _retryGate.reset();
              _requestFetch();
            } else if (state == SignalRConnectionState.failed ||
                state == SignalRConnectionState.disconnected) {
              _retryLater();
            }
          });
        }
        if (_retryGate.shouldDefer(
          sessionChanged: sessionChanged,
          epochChanged: epochChanged,
        )) {
          continue;
        }
        try {
          await _client!.connect();
        } catch (_) {
          _retryLater();
        }
      }
    } finally {
      _reconciling = false;
      if (_reconcileAgain) _schedule();
    }
  }

  void _retryLater() {
    if (!_allowed || _retry?.isActive == true) return;
    final delay = _retryGate.scheduleFailure();
    _retry = Timer(delay, _schedule);
  }

  /// Push messages are refresh hints, never an authorized data source.
  void refreshFromPush() {
    if (!_allowed) return;
    _requestFetch();
  }

  void _requestFetch() {
    _fetchAgain = true;
    if (!_fetching) unawaited(_fetch());
  }

  Future<void> _fetch() async {
    _fetching = true;
    try {
      while (_fetchAgain) {
        _fetchAgain = false;
        if (!_allowed) continue;
        final generation = CacheSession.instance.generation;
        final epoch = CacheAuthorizationFence.instance.epoch;
        bool valid() =>
            _allowed &&
            generation == CacheSession.instance.generation &&
            epoch == CacheAuthorizationFence.instance.epoch;
        try {
          // Scan unread internal events, not arbitrary SignalR payloads.
          // Limit each pass to avoid unbounded work on very large inboxes.
          var offset = 0;
          final newEvents = <String>{};
          var rolesChanged = false;
          for (var pageIndex = 0; pageIndex < 10 && valid(); pageIndex++) {
            final page = await _repository.list(
              offset: offset,
              source: 'internal',
              isRead: false,
            );
            if (!valid()) break;
            for (final event in page.items) {
              if (!event.changesAccess ||
                  _seenAccessEvents.contains(event.id)) {
                continue;
              }
              newEvents.add(event.id);
              rolesChanged =
                  rolesChanged ||
                  event.eventType == 'authorization.roles.changed';
            }
            final next = page.nextOffset;
            if (next == null || next <= offset) break;
            offset = next;
          }
          if (!valid()) continue;
          if (newEvents.isNotEmpty) {
            // Validate the session rather than logging out on an old unread event.
            // Revoked refresh sessions are cleared by TokenRefreshService.
            if (rolesChanged) {
              final access = await SecureStorageService.instance.getToken();
              if (!valid()) continue;
              if (access == null || access.isEmpty) {
                await CurrentUserService.instance.clearUser(
                  expectedGeneration: generation,
                );
                continue;
              }
              final outcome = await TokenRefreshService.instance.refresh(
                failedAccessToken: access,
                generation: generation,
              );
              if (generation != CacheSession.instance.generation ||
                  CacheSession.instance.isBlocked) {
                continue;
              }
              if (outcome != RefreshOutcome.refreshed) {
                await CurrentUserService.instance.clearUser(
                  expectedGeneration: generation,
                );
                continue;
              }
            }
            _seenAccessEvents.addAll(newEvents);
            await PermissionRuntime.instance.refresh();
          }
        } catch (_) {
          // Do not expose transport or protected response details.
        } finally {
          if (generation == CacheSession.instance.generation && _allowed) {
            _changes.add(null);
          }
        }
      }
    } finally {
      _fetching = false;
      if (_fetchAgain) _requestFetch();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _retry?.cancel();
      _retry = null;
      _retryGate.reset();
      _schedule();
      _requestFetch();
    }
  }
}
