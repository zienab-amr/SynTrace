import 'package:syntrace/features/live_meetings/presentation/screens/live_meeting_call_screen.dart';

import 'dart:async';

import 'package:syntrace/features/notifications/data/services/push_notification_runtime.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

import 'package:syntrace/core/cache/cache_service.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/interceptors/permission_refresh_interceptor.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/router/app_router.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/services/self_profile_service.dart';
import 'package:syntrace/core/services/chat_local_storage_service.dart';
import 'package:syntrace/core/sync/services/sync_runtime.dart';
import 'package:syntrace/core/sync/services/sync_task_registration.dart';
import 'package:syntrace/core/theme/app_theme.dart';
import 'package:syntrace/core/theme/theme_controller.dart';
import 'package:syntrace/features/notifications/data/services/notification_runtime.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  usePathUrlStrategy();

  try {
    ApiClient.instance.init();
  } on FormatException catch (error) {
    // No credentials, cache or network services are initialized on invalid
    // deployment settings. Show a safe configuration error instead of a blank app.
    runApp(_ConfigurationErrorApp(message: error.message));
    return;
  }
  ApiClient.instance.dio.interceptors.insert(
    1,
    PermissionRefreshInterceptor(
      onRefreshRequired: PermissionRuntime.instance.onRefreshRequired,
    ),
  );

  // Restore the session only after the cache is ready for invalidation.
  await Future.wait<void>([
    _restoreSession(),
    ThemeController.initialize(),
    _purgeHistory(),
  ]);

  PermissionRuntime.instance.initialize();
  NotificationRuntime.instance.initialize();

  if (CacheService.instance.isInitialized) {
    SyncTaskRegistration.registerAll();
    SyncRuntime.instance.initialize();
  }

  runApp(const SynTraceApp());
  unawaited(PushNotificationRuntime.instance.initialize());
  if (CurrentUserService.instance.user != null) {
    unawaited(_refreshRestoredProfile());
  }
}

Future<void> _restoreSession() async {
  try {
    await CacheService.instance.initialize();
  } catch (_) {
    debugPrint('Local cache initialization failed.');
  }
  await CurrentUserService.instance.loadFromStorage();
}

Future<void> _purgeHistory() async {
  try {
    await ChatLocalStorageService.purgeLegacyHistory();
  } catch (_) {
    debugPrint('Legacy conversation cleanup could not be confirmed.');
  }
}

Future<void> _refreshRestoredProfile() async {
  try {
    await SelfProfileService().refresh();
  } catch (_) {
    debugPrint('Profile refresh unavailable.');
  }
}

class SynTraceApp extends StatelessWidget {
  const SynTraceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider.value(value: SyncRuntime.instance.cubit),
        BlocProvider.value(value: PermissionRuntime.instance.cubit),
      ],
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: ThemeController.themeMode,
        builder: (context, mode, _) {
          return MaterialApp.router(
            title: 'SynTrace',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: mode,
            themeAnimationDuration: const Duration(milliseconds: 180),
            themeAnimationCurve: Curves.easeInOut,
            builder: (_, child) {
              // go_router 14 and flutter_markdown 0.7 still resolve SDK
              // MaterialLocalizations and Theme. Retire with those versions.
              // ignore: deprecated_member_use
              return MaterialUiCompatibilityBridge(
                child: MeetingSessionHost(child: child!),
              );
            },
            routerConfig: appRouter,
          );
        },
      ),
    );
  }
}

class _ConfigurationErrorApp extends StatelessWidget {
  const _ConfigurationErrorApp({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SynTrace',
    debugShowCheckedModeBanner: false,
    theme: AppTheme.lightTheme,
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.settings_outlined, size: 40),
                const SizedBox(height: 16),
                Text(
                  'Deployment configuration required',
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(message, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                const Text(
                  'Contact your administrator to configure this build.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
