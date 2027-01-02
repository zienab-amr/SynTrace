import 'package:syntrace/features/splash/presentation/widgets/splash_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/services/session_navigation_service.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _checkNavigation();
  }

  Future<void> _checkNavigation() async {
    if (!mounted) return;

    try {
      final destination = await SessionNavigationService.resolveDestination();

      if (!mounted ||
          GoRouter.of(context).routeInformationProvider.value.uri.path !=
              AppRoutes.splash) {
        return;
      }

      context.go(
        destination == AppRoutes.login ? AppRoutes.intro : destination,
      );
    } catch (_) {
      if (!mounted ||
          GoRouter.of(context).routeInformationProvider.value.uri.path !=
              AppRoutes.splash) {
        return;
      }

      context.go(AppRoutes.login);
    }
  }

  @override
  Widget build(BuildContext context) {
    return const SplashView();
  }
}
