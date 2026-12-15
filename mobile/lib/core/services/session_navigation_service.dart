import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/services/secure_storage_service.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/features/onboarding/data/onboarding_service.dart';

class SessionNavigationService {
  SessionNavigationService._();

  static Future<String> resolveDestination() async {
    final storage = SecureStorageService.instance;
    final session = CacheSession.instance;
    final generation = session.generation;
    final user = CurrentUserService.instance.user;

    final isLoggedIn = await storage.isLoggedIn();

    if (session.isBlocked ||
        session.generation != generation ||
        !isLoggedIn ||
        user == null ||
        user.id.trim().isEmpty ||
        user.tenantId == null ||
        user.tenantId!.trim().isEmpty) {
      return AppRoutes.login;
    }

    final permissions = PermissionRuntime.instance;
    final ready = await permissions.ensureReady();
    if (session.isBlocked || session.generation != generation) {
      return AppRoutes.login;
    }
    // Unknown or denied grants never authorize a setup write.
    if (!ready) return AppRoutes.onboarding;
    if (!permissions.cubit.allows(OnboardingService.permission)) {
      return AppRoutes.dashboard;
    }
    try {
      final snapshot = await OnboardingService().load();
      if (session.isBlocked || session.generation != generation) {
        return AppRoutes.login;
      }
      return destinationFor(
        canManageOnboarding: true,
        onboardingCompleted: snapshot.isFinished,
      );
    } catch (_) {
      if (session.isBlocked || session.generation != generation) {
        return AppRoutes.login;
      }
      // Do not infer completion from a failed read. The wizard can reload.
      return AppRoutes.onboarding;
    }
  }

  static String destinationFor({
    required bool canManageOnboarding,
    required bool? onboardingCompleted,
  }) {
    return canManageOnboarding && onboardingCompleted != true
        ? AppRoutes.onboarding
        : AppRoutes.dashboard;
  }
}
