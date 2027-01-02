import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/management_permission_policy.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/features/onboarding/data/onboarding_service.dart';
import 'package:syntrace/features/onboarding/presentation/cubit/onboarding_cubit.dart';
import 'package:syntrace/features/onboarding/presentation/cubit/onboarding_state.dart';
import 'package:syntrace/features/onboarding/presentation/widgets/onboarding_navigation.dart';
import 'package:syntrace/features/onboarding/presentation/widgets/onboarding_progress.dart';
import 'package:syntrace/features/onboarding/presentation/widgets/steps/finish_step.dart';
import 'package:syntrace/features/onboarding/presentation/widgets/steps/organization_info_step.dart';
import 'package:syntrace/features/onboarding/presentation/widgets/steps/preferences_step.dart';
import 'package:syntrace/features/onboarding/presentation/widgets/steps/team_setup_step.dart';
import 'package:syntrace/features/onboarding/presentation/widgets/steps/welcome_step.dart';

class OnboardingWizardScreen extends StatefulWidget {
  const OnboardingWizardScreen({super.key});

  @override
  State<OnboardingWizardScreen> createState() => _OnboardingWizardScreenState();
}

class _OnboardingWizardScreenState extends State<OnboardingWizardScreen> {
  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      _reload();
    });
  }

  Future<void> _reload() async {
    final ready = await PermissionRuntime.instance.ensureReady();
    if (!mounted) return;
    if (ready &&
        !PermissionRuntime.instance.cubit.allows(
          OnboardingService.permission,
        )) {
      context.go(AppRoutes.dashboard);
      return;
    }
    await context.read<OnboardingCubit>().start();
  }

  @override
  Widget build(BuildContext context) {
    final allowed = context.watch<PermissionCubit>().allows(
      OnboardingService.permission,
    );
    return BlocListener<PermissionCubit, PermissionState>(
      listener: (context, permission) {
        if (!permission.allows(OnboardingService.permission)) {
          context.read<OnboardingCubit>().invalidateAccess();
        }
      },
      child: BlocConsumer<OnboardingCubit, OnboardingState>(
        listener: (context, state) {
          if (state is OnboardingCompleted) {
            context.go(AppRoutes.dashboard);
          }

          if (state is OnboardingError) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(state.message),
                  backgroundColor: Theme.of(context).colorScheme.error,
                  behavior: SnackBarBehavior.floating,
                  duration: const Duration(seconds: 5),
                ),
              );
          }
        },
        builder: (context, state) {
          final theme = Theme.of(context);

          return PopScope(
            canPop: state is! OnboardingLoading,
            child: Scaffold(
              backgroundColor: theme.scaffoldBackgroundColor,
              body: Stack(
                children: [
                  SafeArea(
                    child: Center(
                      child: Container(
                        constraints: const BoxConstraints(
                          maxWidth: 720, maxHeight: 850,
                        ),
                        margin: MediaQuery.sizeOf(context).width >= 780 &&
                                MediaQuery.sizeOf(context).height >= 660
                            ? const EdgeInsets.symmetric(vertical: 24)
                            : EdgeInsets.zero,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: theme.colorScheme.outlineVariant),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: allowed && state is OnboardingInProgress
                            ? _WizardContent(state: state)
                            : state is OnboardingError || !allowed
                            ? _WizardRetry(
                                message: state is OnboardingError
                                    ? state.message
                                    : 'Workspace setup access is unavailable.',
                                onRetry: _reload,
                              )
                            : const _WizardLoading(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _WizardContent extends StatelessWidget {
  final OnboardingInProgress state;

  const _WizardContent({required this.state});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<OnboardingCubit>();

    return Column(
      children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 210),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) {
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0.025, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              );
            },
            child: SizedBox.expand(
              key: ValueKey(state.currentStep),
              child: _buildStep(context),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: OnboardingProgress(
            currentStep: state.currentStep,
            totalSteps: OnboardingInProgress.totalSteps,
          ),
        ),
        TextButton(
          onPressed: () async {
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: const Text('Skip workspace setup?'),
                content: const Text(
                  'This records the organization setup as dismissed. Unsaved member forms will be discarded. You can configure resources later in SynTrace.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: const Text('Skip setup'),
                  ),
                ],
              ),
            );
            if (confirmed == true && context.mounted) await cubit.dismiss();
          },
          child: const Text('Skip workspace setup'),
        ),
        OnboardingNavigation(
          canGoBack: !state.isFirstStep,
          canGoNext: state.canGoNext,
          isLastStep: state.isLastStep,
          onBack: cubit.previousStep,
          onNext: cubit.nextStep,
          onSkip: state.currentStep == 2 && state.data.teamMembers.isEmpty
              ? cubit.nextStep
              : null,
        ),
      ],
    );
  }

  Widget _buildStep(BuildContext context) {
    final cubit = context.read<OnboardingCubit>();
    final data = state.data;

    switch (state.currentStep) {
      case 0:
        return const _CenteredStep(child: WelcomeStep());

      case 1:
        return _CenteredStep(
          child: OrganizationInfoStep(
            organizationName: data.organizationName,
            industry: data.industry,
            customIndustry: data.customIndustry,
            teamSize: data.teamSize,
            onNameChanged: cubit.updateOrganizationName,
            onIndustryChanged: cubit.updateIndustry,
            onCustomIndustryChanged: cubit.updateCustomIndustry,
            onTeamSizeChanged: cubit.updateTeamSize,
          ),
        );

      case 2:
        if (!ManagementPermissionPolicy.canCreateEmployee(
          context.watch<PermissionCubit>().allows,
        )) {
          return const _CenteredStep(
            child: Text(
              'Team creation requires additional permission. You can continue without creating members.',
            ),
          );
        }
        return TeamSetupStep(
          teamMembers: data.teamMembers,
          onAdd: cubit.addTeamMember,
          onRemove: cubit.removeTeamMember,
        );

      case 3:
        return PreferencesStep(
          isDarkMode: data.isDarkMode,
          notificationsEnabled: data.notificationsEnabled,
          onDarkModeChanged: cubit.updateDarkMode,
          onNotificationsChanged: cubit.updateNotifications,
        );

      case 4:
        return FinishStep(data: data, readiness: state.readiness);

      default:
        return const SizedBox.shrink();
    }
  }
}

class _CenteredStep extends StatelessWidget {
  final Widget child;

  const _CenteredStep({required this.child});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: child,
        ),
      ),
    );
  }
}

class _WizardLoading extends StatelessWidget {
  const _WizardLoading();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 14),
          Text(
            'Preparing your workspace...',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text('Please wait a moment.', style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _WizardRetry extends StatelessWidget {
  const _WizardRetry({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.error_outline, size: 36),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        FilledButton(onPressed: onRetry, child: const Text('Reload setup')),
        TextButton(
          onPressed: () => context.go(AppRoutes.dashboard),
          child: const Text('Open workspace'),
        ),
      ],
    ),
  );
}
