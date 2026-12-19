import 'package:syntrace/features/live_meetings/presentation/screens/live_meeting_call_screen.dart';
import 'dart:async';
import 'package:syntrace/features/notifications/data/services/push_notification_runtime.dart';

import 'package:flutter/material.dart';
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

  ApiClient.instance.init();
  ApiClient.instance.dio.interceptors.insert(
    1,
    PermissionRefreshInterceptor(
      onRefreshRequired: PermissionRuntime.instance.onRefreshRequired,
    ),
  );

  try {
    await CacheService.instance.initialize();
  } catch (_) {
    debugPrint('Local cache initialization failed.');
  }

  await Future.wait<void>([
    ThemeController.initialize(),
    CurrentUserService.instance.loadFromStorage(),
  ]);

  try {
    await ChatLocalStorageService.purgeLegacyHistory();
  } catch (_) {
    debugPrint('Legacy conversation cleanup could not be confirmed.');
  }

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
            builder: (_, child) => MeetingSessionHost(child: child!),
            routerConfig: appRouter,
          );
        },
      ),
    );
  }
}
