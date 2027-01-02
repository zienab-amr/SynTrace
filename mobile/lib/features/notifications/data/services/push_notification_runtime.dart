import 'package:dio/dio.dart';
import 'package:syntrace/core/router/app_router.dart';
import 'package:syntrace/core/router/routes.dart';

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
import 'apns_readiness.dart';

class PushNotificationRuntime with WidgetsBindingObserver {
  PushNotificationRuntime._();

  static final instance = PushNotificationRuntime._();

  final _repository = PushDeviceRepository();

  bool _initialized = false;

  int? _pendingTapGeneration;
  Timer? _tapRetry;
  bool _openingInbox = false;
  int _tapAttempts = 0;
  bool _running = false;
  bool _pending = false;
  bool _permissionRequested = false;
  int _tokenRevision = 0;
  bool _tokenResetRequired = false;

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
        _tokenRevision++;
        _registeredToken = null;
        _schedule();
      });

      // The API sends message.token. FIDs require a separate server rollout.
      // ignore: deprecated_member_use
      _messaging.onTokenRefresh.listen((_) {
        if (kDebugMode) {
          debugPrint('[FCM-QA] Firebase token refreshed');
        }
        _tokenRevision++;
        _registeredToken = null;
        _schedule();
      });

      FirebaseMessaging.onMessage.listen(_handleMessage);

      FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);

      WidgetsBinding.instance.addObserver(this);

      final initial = await _messaging.getInitialMessage();

      if (initial != null) {
        _handleNotificationTap(initial);
      }

      _schedule();
    } catch (_) {
      debugPrint('Push notification initialization unavailable.');
    }
  }

  void _handleMessage(RemoteMessage message) {
    if (kDebugMode && message.data['type'] == 'notificationsChanged') {
      debugPrint('[FCM-QA] Foreground push received');
    }
    if (!_allowed) return;

    if (message.data['type'] == 'notificationsChanged') {
      NotificationRuntime.instance.refreshFromPush();
    }
  }

  void _handleNotificationTap(RemoteMessage message) {
    if (message.data['type'] != 'notificationsChanged' || !_authenticated) {
      return;
    }

    _pendingTapGeneration = CacheSession.instance.generation;
    _tapAttempts = 0;

    if (kDebugMode) {
      debugPrint('[FCM-QA] Notification opened');
    }

    unawaited(_openPendingInbox());
  }

  Future<void> _openPendingInbox() async {
    final generation = _pendingTapGeneration;

    if (generation == null || _openingInbox) return;

    if (!_authenticated || CacheSession.instance.generation != generation) {
      _pendingTapGeneration = null;
      _tapRetry?.cancel();
      return;
    }

    final location = appRouter.routerDelegate.currentConfiguration.uri.path;

    final waitingForStartup =
        location == AppRoutes.splash || location == AppRoutes.onboarding;

    final authRoute =
        location == AppRoutes.login ||
        location == AppRoutes.signup ||
        location == AppRoutes.intro ||
        location == AppRoutes.verifyOtp ||
        location == AppRoutes.forgotPassword;

    if (authRoute) {
      _pendingTapGeneration = null;
      _tapRetry?.cancel();
      return;
    }

    if (waitingForStartup ||
        PermissionRuntime.instance.cubit.state.snapshot == null) {
      if (_tapAttempts++ >= 60) {
        _pendingTapGeneration = null;
        return;
      }

      _tapRetry?.cancel();
      _tapRetry = Timer(
        const Duration(milliseconds: 500),
        () => unawaited(_openPendingInbox()),
      );
      return;
    }

    _pendingTapGeneration = null;
    _tapRetry?.cancel();

    if (!_valid(generation)) return;

    _openingInbox = true;

    try {
      NotificationRuntime.instance.refreshFromPush();

      if (location != AppRoutes.notifications) {
        appRouter.go(AppRoutes.notifications);
      }

      if (kDebugMode) {
        debugPrint('[FCM-QA] Notification inbox requested');
      }
    } finally {
      _openingInbox = false;
    }
  }

  void _schedule() {
    if (_pendingTapGeneration != null) {
      unawaited(_openPendingInbox());
    }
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
        final tokenRevision = _tokenRevision;
        String stage = 'session';

        try {
          if (_observedGeneration != generation) {
            final previous = _observedGeneration;

            _observedGeneration = generation;
            _deviceId = null;
            _registeredToken = null;
            _registeredGeneration = null;

            if (previous != null) {
              _tokenResetRequired = true;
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

          if (_tokenResetRequired) {
            try {
              // Revoke the same token format registered with this server.
              // ignore: deprecated_member_use
              await _messaging.deleteToken();

              if (!_valid(generation)) continue;

              _tokenResetRequired = false;
            } catch (_) {
              debugPrint('Push token reset unavailable.');
              continue;
            }
          }

          stage = 'device-status';
          final enabled = await _repository.isEnabled(generation: generation);

          if (kDebugMode) {
            debugPrint('[FCM-QA] Backend push enabled: $enabled');
          }

          if (!_valid(generation)) continue;

          if (!enabled) {
            await _cleanupRegistration(generation);
            continue;
          }

          stage = 'notification-permission';
          var settings = await _messaging.getNotificationSettings();

          if (!_valid(generation)) continue;

          final shouldRequestPermission =
              settings.authorizationStatus ==
                  AuthorizationStatus.notDetermined ||
              (defaultTargetPlatform == TargetPlatform.android &&
                  settings.authorizationStatus == AuthorizationStatus.denied);

          if (shouldRequestPermission && !_permissionRequested) {
            _permissionRequested = true;

            settings = await _messaging.requestPermission(
              alert: true,
              badge: true,
              sound: true,
            );
          }

          if (!_valid(generation)) continue;

          if (settings.authorizationStatus != AuthorizationStatus.authorized &&
              settings.authorizationStatus != AuthorizationStatus.provisional) {
            await _cleanupRegistration(generation);
            continue;
          }

          if (defaultTargetPlatform == TargetPlatform.iOS) {
            stage = 'apns-token';
            final ready = await waitForApns(
              readToken: _messaging.getAPNSToken,
              isCurrent: () => _valid(generation) && tokenRevision == _tokenRevision,
            );
            if (!ready || !_valid(generation) || tokenRevision != _tokenRevision) {
              continue;
            }
          }

          stage = 'firebase-token';
          // register() returns no token. Never send a Firebase installation ID as a token.
          // ignore: deprecated_member_use
          final token = await _messaging.getToken();

          if (!_valid(generation) || token == null || token.isEmpty) {
            continue;
          }

          if (_registeredGeneration == generation &&
              _registeredToken == token &&
              _deviceId != null) {
            continue;
          }

          stage = 'session-refresh-token';
          final refreshToken = await SecureStorageService.instance
              .getRefreshToken();

          if (!_valid(generation) ||
              refreshToken == null ||
              refreshToken.isEmpty) {
            continue;
          }

          stage = 'device-register';
          final id = await _repository.register(
            token: token,
            platform: _platform,
            refreshToken: refreshToken,
            generation: generation,
          );

          if (!_valid(generation)) continue;

          final previousId = _deviceId;

          _deviceId = id;

          if (kDebugMode) {
            debugPrint('[FCM-QA] Device registration confirmed');
          }
          _registeredToken = tokenRevision == _tokenRevision ? token : null;

          if (tokenRevision != _tokenRevision) {
            _pending = true;
          }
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
        } catch (error) {
          if (kDebugMode) {
            if (error is DioException) {
              debugPrint(
                '[FCM-QA] Failed stage=$stage '
                'HTTP=${error.response?.statusCode} '
                'networkType=${error.type.name}',
              );
            } else if (error is FirebaseException) {
              debugPrint(
                '[FCM-QA] Failed stage=$stage '
                'firebaseCode=${error.code}',
              );
            } else {
              debugPrint(
                '[FCM-QA] Failed stage=$stage '
                'errorType=${error.runtimeType}',
              );
            }
          }
          debugPrint('Push registration unavailable.');
        }
      }
    } finally {
      _running = false;

      if (_pending) _schedule();
    }
  }

  Future<void> _cleanupRegistration(int generation) async {
    final id = _deviceId;

    if (!_authenticated ||
        CacheSession.instance.generation != generation ||
        _registeredGeneration != generation ||
        id == null) {
      return;
    }

    await _repository.unregister(deviceId: id, generation: generation);

    if (CacheSession.instance.generation == generation && _deviceId == id) {
      _deviceId = null;
      _registeredToken = null;
      _registeredGeneration = null;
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
