import 'package:syntrace/core/config/oauth_config.dart';
import 'package:syntrace/features/settings/presentation/screens/invalid_oauth_callback_screen.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/features/chat/presentation/jira_write/jira_write_screen.dart';
import 'package:syntrace/features/meetings/presentation/screens/meeting_contract_screen.dart';
import 'package:syntrace/features/traceability/presentation/traceability_screen.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import 'package:syntrace/shared/widgets/layouts/project_workflow_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:syntrace/features/live_meetings/presentation/screens/project_live_meetings_screen.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/auth/presentation/cubit/forgot_password_cubit.dart';
import 'package:syntrace/features/auth/presentation/screens/forgot_password_screen.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/features/projects/presentation/widgets/knowledge/knowledge_library_screen.dart';
import 'package:syntrace/features/audit/presentation/cubit/audit_cubit.dart';
import 'package:syntrace/features/audit/presentation/screens/audit_screen.dart';
import 'package:syntrace/core/permissions/permission_route_gate.dart';
import 'package:syntrace/features/auth/presentation/cubit/login_cubit.dart';
import 'package:syntrace/features/auth/presentation/cubit/signup_cubit.dart';
import 'package:syntrace/features/auth/presentation/screens/login_screen.dart';
import 'package:syntrace/features/auth/presentation/screens/otp_screen.dart';
import 'package:syntrace/features/auth/presentation/screens/signup_screen.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_cubit.dart';
import 'package:syntrace/features/chat/presentation/screens/chat_screen.dart';
import 'package:syntrace/features/dashboard/presentation/cubit/dashboard_cubit.dart';
import 'package:syntrace/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:syntrace/features/employees/presentation/cubit/employees_cubit.dart';
import 'package:syntrace/features/employees/presentation/screens/employees_screen.dart';
import 'package:syntrace/core/services/session_navigation_service.dart';
import 'package:syntrace/features/graph/presentation/screens/workspace_graph_screen.dart';
import 'package:syntrace/features/intro/presentation/screens/intro_screen.dart';
import 'package:syntrace/features/meetings/presentation/cubit/meeting_notes_cubit.dart';
import 'package:syntrace/features/meetings/presentation/screens/meeting_notes_screen.dart';
import 'package:syntrace/features/notifications/presentation/cubit/jira_events_cubit.dart';
import 'package:syntrace/features/notifications/presentation/screens/jira_activity_screen.dart';
import 'package:syntrace/features/notifications/presentation/screens/notification_center_screen.dart';
import 'package:syntrace/features/profile/presentation/screens/employee_profile_screen.dart';
import 'package:syntrace/features/projects/presentation/cubit/projects_cubit.dart';
import 'package:syntrace/features/projects/presentation/screens/create_project_screen.dart';
import 'package:syntrace/features/projects/presentation/screens/project_details_screen.dart';
import 'package:syntrace/features/projects/presentation/screens/projects_screen.dart';
import 'package:syntrace/features/role/presentation/cubit/roles_cubit.dart';
import 'package:syntrace/features/role/presentation/screens/roles_screen.dart';
import 'package:syntrace/features/settings/presentation/cubit/jira/jira_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/github/github_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/settings_cubit.dart';
import 'package:syntrace/features/settings/presentation/screens/jira_callback_screen.dart';
import 'package:syntrace/features/settings/presentation/screens/github_callback_screen.dart';
import 'package:syntrace/features/settings/presentation/screens/settings_screen.dart';
import 'package:syntrace/features/splash/presentation/screens/splash_screen.dart';
import 'package:syntrace/features/onboarding/presentation/cubit/onboarding_cubit.dart';
import 'package:syntrace/features/onboarding/presentation/screens/onboarding_wizard_screen.dart';
import 'package:syntrace/features/tasks/presentation/screens/tasks_screen.dart';
import 'package:syntrace/shared/widgets/app_shell.dart';
import 'package:syntrace/features/projects/presentation/screens/clients_screen.dart';

final appRouter = GoRouter(
  initialLocation: AppRoutes.splash,
  // Let Android App Links / iOS Universal Links provide the initial route.
  overridePlatformDefaultLocation: false,
  refreshListenable: CurrentUserService.instance.userNotifier,
  redirect: (context, state) {
    const publicRoutes = {
      AppRoutes.splash,
      AppRoutes.intro,
      AppRoutes.login,
      AppRoutes.signup,
      AppRoutes.verifyOtp,
      AppRoutes.forgotPassword,
    };
    if (CurrentUserService.instance.user == null &&
        !publicRoutes.contains(state.matchedLocation)) {
      return AppRoutes.login;
    }
    return null;
  },
  routes: [
    // ═══ Splash ═══
    GoRoute(
      path: AppRoutes.splash,
      builder: (context, state) => const SplashScreen(),
    ),

    // ═══ Auth ═══
    GoRoute(
      path: AppRoutes.forgotPassword,
      builder: (context, state) => BlocProvider(
        create: (_) => ForgotPasswordCubit(),
        child: ForgotPasswordScreen(
          initialEmail: state.extra is String ? state.extra as String : '',
        ),
      ),
    ),
    GoRoute(
      path: AppRoutes.login,
      builder: (context, state) => BlocProvider(
        create: (context) => LoginCubit(),
        child: const LoginScreen(),
      ),
    ),
    GoRoute(
      path: AppRoutes.signup,
      builder: (context, state) => BlocProvider(
        create: (context) => SignupCubit(),
        child: const SignupScreen(),
      ),
    ),
    GoRoute(
      path: AppRoutes.verifyOtp,
      builder: (context, state) {
        final email = state.extra as String? ?? '';
        return BlocProvider(
          create: (context) => SignupCubit(),
          child: OtpScreen(email: email),
        );
      },
    ),
    GoRoute(
      path: AppRoutes.intro,
      builder: (context, state) => const IntroScreen(),
    ),

    // ═══ Onboarding ═══
    GoRoute(
      path: AppRoutes.onboarding,
      redirect: (context, state) async {
        final destination = await SessionNavigationService.resolveDestination();
        return destination == AppRoutes.onboarding ? null : destination;
      },
      builder: (context, state) => BlocProvider(
        create: (context) => OnboardingCubit(),
        child: const OnboardingWizardScreen(),
      ),
    ),

    GoRoute(
      path: '/settings/jira-callback',
      redirect: (context, state) {
        final canonical = state.uri.replace(path: AppRoutes.jiraCallback);
        final result = OAuthCallbackPayload.parse(
          canonical,
          provider: OAuthProvider.jira,
          isWeb: kIsWeb,
          appLinkHost: OAuthConfig.appLinkHost,
          browserUri: Uri.base,
        );
        // Do not discard an invalid origin or fragment and then accept a
        // legacy alias as a valid callback.
        return result == null
            ? AppRoutes.jiraCallback
            : Uri(
                path: AppRoutes.jiraCallback,
                query: canonical.query,
              ).toString();
      },
    ),
    GoRoute(
      path: AppRoutes.jiraCallback,
      builder: (context, state) {
        final result = OAuthCallbackPayload.parse(
          state.uri,
          provider: OAuthProvider.jira,
          isWeb: kIsWeb,
          appLinkHost: OAuthConfig.appLinkHost,
          browserUri: Uri.base,
        );
        if (result == null) return const InvalidOAuthCallbackScreen();
        return BlocProvider(
          key: ValueKey((result.status, result.selectionId)),
          create: (context) => JiraCubit(callbackOnly: true),
          child: JiraCallbackScreen(
            status: result.status,
            pendingId: result.selectionId,
          ),
        );
      },
    ),
    GoRoute(
      path: AppRoutes.githubCallback,
      builder: (context, state) {
        final result = OAuthCallbackPayload.parse(
          state.uri,
          provider: OAuthProvider.github,
          isWeb: kIsWeb,
          appLinkHost: OAuthConfig.appLinkHost,
          browserUri: Uri.base,
        );
        if (result == null) return const InvalidOAuthCallbackScreen();
        return BlocProvider(
          key: ValueKey((result.status, result.selectionId)),
          create: (context) => GitHubCubit(callbackOnly: true),
          child: GitHubCallbackScreen(
            status: result.status,
            completionId: result.selectionId,
          ),
        );
      },
    ),

    // ═══ Main App (With Sidebar) ═══
    ShellRoute(
      builder: (context, state, child) => AppShell(child: child),
      routes: [
        // Dashboard
        GoRoute(
          path: AppRoutes.dashboard,
          builder: (context, state) => BlocProvider(
            create: (context) => DashboardCubit(),
            child: const DashboardScreen(),
          ),
        ),
        GoRoute(
          path: AppRoutes.jiraActivity,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (context) => BlocProvider(
              create: (context) => JiraEventsCubit()..loadEvents(),
              child: const JiraActivityScreen(),
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.notifications,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (context) => const NotificationCenterScreen(),
          ),
        ),
        // Chat
        GoRoute(
          path: AppRoutes.chat,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (context) => BlocProvider(
              create: (context) => ChatCubit(),
              child: ChatScreen(
                openHistory: state.uri.queryParameters['history'] == '1',
              ),
            ),
          ),
        ),

        // Graph
        GoRoute(
          path: AppRoutes.graph,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (context) => WorkspaceGraphScreen(
              project: state.extra is ProjectGraphSearch
                  ? state.extra as ProjectGraphSearch
                  : null,
            ),
          ),
        ),

        // Project-scoped tools use the same authorized project list and
        // existing feature pages; no duplicate backend operation.
        GoRoute(
          path: AppRoutes.traceability,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (_) => BlocProvider(
              create: (_) => ProjectsCubit()..loadProjects(),
              child: const ProjectWorkflowScreen(traceability: true),
            ),
          ),
        ),
        GoRoute(
          path: '${AppRoutes.traceability}/:id',
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (_) =>
                TraceabilityScreen(projectId: state.pathParameters['id']!),
          ),
        ),
        GoRoute(
          path: AppRoutes.liveMeetings,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (_) => BlocProvider(
              create: (_) => ProjectsCubit()..loadProjects(),
              child: const ProjectWorkflowScreen(traceability: false),
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.jiraWrite,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (_) => BlocProvider(
              create: (_) => ProjectsCubit(),
              child: const JiraWriteScreen(inWorkspace: true),
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.meetingAi,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (_) => AppPageScaffold(
              title: 'Meeting AI',
              subtitle: 'Analyze meeting transcripts and documents.',
              child: MeetingContractScreen(
                embedded: true,
                access: PermissionRuntime.instance.cubit.state,
              ),
            ),
          ),
        ),

        // Projects
        GoRoute(
          path: AppRoutes.projects,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (context) => BlocProvider(
              create: (context) => ProjectsCubit(),
              child: ProjectsScreen(
                key: ValueKey(state.extra is String ? state.extra : null),
                initialSearch: state.extra is String
                    ? state.extra as String
                    : null,
              ),
            ),
          ),
        ),

        // Create Project Screen
        GoRoute(
          path: AppRoutes.createProject,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (_) => const CreateProjectScreen(),
          ),
        ),

        GoRoute(
          path: '/projects/clients',
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (_) => const ClientsScreen(),
          ),
        ),

        GoRoute(
          path: '/projects/:id/live-meetings',
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (_) => ProjectLiveMeetingsScreen(
              projectId: state.pathParameters['id']!,
            ),
          ),
        ),
        // Project Details
        GoRoute(
          path: '/projects/:id',
          builder: (context, state) {
            final id = state.pathParameters['id']!;
            return PermissionRouteGate(
              path: state.uri.path,
              builder: (_) => ProjectDetailsScreen(projectId: id),
            );
          },
        ),
        GoRoute(
          path: AppRoutes.workspace,
          redirect: (context, state) => AppRoutes.dashboard,
        ),

        GoRoute(
          path: AppRoutes.developers,
          redirect: (context, state) => AppRoutes.employees,
        ),
        GoRoute(
          path: AppRoutes.employees,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (context) => BlocProvider(
              create: (context) => EmployeesCubit(),
              child: const AllEmployeesScreen(),
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.tasks,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (context) => const TasksScreen(),
          ),
        ),
        GoRoute(
          path: AppRoutes.profile,
          redirect: (context, state) => "${AppRoutes.settings}?tab=profile",
        ),

        GoRoute(
          path: '/profile/:id',
          builder: (context, state) {
            final id = state.pathParameters['id']!;
            return PermissionRouteGate(
              path: state.uri.path,
              builder: (_) => EmployeeProfileScreen(employeeId: id),
            );
          },
        ),

        // Meetings
        GoRoute(
          path: AppRoutes.meetings,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (context) => BlocProvider(
              create: (context) => MeetingNotesCubit(),
              child: const MeetingNotesScreen(savedOnly: true),
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.roles,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (context) => BlocProvider(
              create: (context) => RolesCubit(),
              child: const RolesScreen(),
            ),
          ),
        ),

        GoRoute(
          path: AppRoutes.knowledgeLibrary,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (_) => const KnowledgeLibraryScreen(),
          ),
        ),

        GoRoute(
          path: AppRoutes.audit,
          builder: (context, state) => PermissionRouteGate(
            path: state.uri.path,
            builder: (_) => BlocProvider(
              create: (_) => AuditCubit()..refresh(),
              child: AuditScreen(
                employeeId: state.extra is String ? state.extra as String : null,
              ),
            ),
          ),
        ),

        // Settings
        GoRoute(
          path: AppRoutes.settings,
          builder: (context, state) => MultiBlocProvider(
            providers: [
              BlocProvider(create: (context) => SettingsCubit()),
              BlocProvider(create: (context) => JiraCubit()),
              BlocProvider(create: (context) => GitHubCubit()),
            ],
            child: SettingsScreen(
              openProfile: state.uri.queryParameters['tab'] == 'profile',
              openIntegrations:
                  state.uri.queryParameters['tab'] == 'integrations',
            ),
          ),
        ),
      ],
    ),
  ],
);
