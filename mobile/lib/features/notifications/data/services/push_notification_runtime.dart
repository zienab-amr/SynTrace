import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:syntrace/firebase_options.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/network/services/token_refresh_service.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/services/secure_storage_service.dart';

import '../push_device_repository.dart';
import 'notification_runtime.dart';

class PushNotificationRuntime with WidgetsBindingObserver {
  PushNotificationRuntime._();

  static final instance = PushNotificationRuntime._();

  final _repository = PushDeviceRepository();

  bool _initialized = false;
  bool _running = false;
  bool _pending = false;

  String? _deviceId;
  String? _registeredToken;
  int? _registeredGeneration;
  int? _observedGeneration;

  String? deviceIdForSession(int generation) {
    if (_registeredGeneration != generation) return null;
    return _deviceId;
  }

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  String get _platform =>
      defaultTargetPlatform == TargetPlatform.android ? 'android' : 'ios';

  bool get _authenticated =>
      !CacheSession.instance.isBlocked &&
      CurrentUserService.instance.user != null;

  bool get _allowed =>
      _authenticated &&
      PermissionRuntime.instance.cubit.allows('Notifications.Read');

  bool _valid(int generation) =>
      _allowed && CacheSession.instance.generation == generation;

  Future<void> initialize() async {
    if (_initialized || !_supported) return;

    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      }

      _initialized = true;

      CurrentUserService.instance.userNotifier.addListener(_schedule);

      PermissionRuntime.instance.cubit.stream.listen((_) => _schedule());

      TokenRefreshService.instance.rotations.listen((_) {
        _registeredToken = null;
        _schedule();
      });

      _messaging.onTokenRefresh.listen((_) => _schedule());

      FirebaseMessaging.onMessage.listen(_handleMessage);

      FirebaseMessaging.onMessageOpenedApp.listen(_handleMessage);

      WidgetsBinding.instance.addObserver(this);

      final initial = await _messaging.getInitialMessage();

      if (initial != null) {
        _handleMessage(initial);
      }

      _schedule();
    } catch (_) {
      debugPrint('Push notification initialization unavailable.');
    }
  }

  void _handleMessage(RemoteMessage message) {
    if (!_allowed) return;

    if (message.data['type'] == 'notificationsChanged') {
      NotificationRuntime.instance.refreshFromPush();
    }
  }

  void _schedule() {
    if (!_initialized) return;

    _pending = true;

    if (!_running) {
      unawaited(_reconcile());
    }
  }

  Future<void> _reconcile() async {
    _running = true;

    try {
      while (_pending) {
        _pending = false;

        final generation = CacheSession.instance.generation;

        try {
          if (_observedGeneration != generation) {
            final previous = _observedGeneration;

            _observedGeneration = generation;
            _deviceId = null;
            _registeredToken = null;
            _registeredGeneration = null;

            if (previous != null) {
              await _messaging.deleteToken();
            }
          }

          if (!_valid(generation)) {
            final id = _deviceId;

            if (_authenticated && id != null) {
              await _repository.unregister(
                deviceId: id,
                generation: generation,
              );

              _deviceId = null;
              _registeredToken = null;
              _registeredGeneration = null;
            }

            continue;
          }

          final enabled = await _repository.isEnabled(generation: generation);

          if (!_valid(generation) || !enabled) continue;

          final settings = await _messaging.requestPermission(
            alert: true,
            badge: true,
            sound: true,
          );

          if (!_valid(generation)) continue;

          if (settings.authorizationStatus != AuthorizationStatus.authorized &&
              settings.authorizationStatus != AuthorizationStatus.provisional) {
            continue;
          }

          if (defaultTargetPlatform == TargetPlatform.iOS) {
            final apnsToken = await _messaging.getAPNSToken();

            if (apnsToken == null || !_valid(generation)) continue;
          }

          final token = await _messaging.getToken();

          if (!_valid(generation) || token == null || token.isEmpty) {
            continue;
          }

          if (_registeredGeneration == generation &&
              _registeredToken == token &&
              _deviceId != null) {
            continue;
          }

          final refreshToken = await SecureStorageService.instance
              .getRefreshToken();

          if (!_valid(generation) ||
              refreshToken == null ||
              refreshToken.isEmpty) {
            continue;
          }

          final id = await _repository.register(
            token: token,
            platform: _platform,
            refreshToken: refreshToken,
            generation: generation,
          );

          if (!_valid(generation)) continue;

          final previousId = _deviceId;

          _deviceId = id;
          _registeredToken = token;
          _registeredGeneration = generation;

          if (previousId != null && previousId != id) {
            try {
              await _repository.unregister(
                deviceId: previousId,
                generation: generation,
              );
            } catch (_) {
              debugPrint('Previous push registration cleanup unavailable.');
            }
          }
        } catch (_) {
          debugPrint('Push registration unavailable.');
        }
      }
    } finally {
      _running = false;

      if (_pending) _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _schedule();

      if (_allowed) {
        NotificationRuntime.instance.refreshFromPush();
      }
    }
  }
}
