import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/services/self_profile_service.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';

import '../cubit/dashboard_cubit.dart';
import '../cubit/dashboard_state.dart';

import '../widgets/dashboard_header.dart';
import '../widgets/web_dashboard_overview.dart';
import '../widgets/dashboard_feedback.dart';

import 'package:syntrace/shared/widgets/design_system/workspace_loading_placeholder.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  @override
  void initState() {
    super.initState();

    context.read<DashboardCubit>().loadDashboard();
  }

  Future<void> _refreshWorkspace() async {
    final dashboard = context.read<DashboardCubit>();
    await Future.wait<void>([dashboard.refresh(), _refreshProfile()]);
  }

  Future<void> _refreshProfile() async {
    try {
      await SelfProfileService().refresh();
    } catch (_) {
      debugPrint('Profile refresh unavailable.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return ColoredBox(
      color: colors.canvas,
      child: ValueListenableBuilder<UserModel?>(
        valueListenable: CurrentUserService.instance.userNotifier,
        builder: (context, user, _) {
          if (user == null) {
            return const Center(
              child: DashboardFeedback(
                icon: Icons.lock_outline,
                message: 'Your workspace is unavailable.',
              ),
            );
          }

          return BlocBuilder<PermissionCubit, PermissionState>(
            bloc: PermissionRuntime.instance.cubit,
            builder: (context, access) {
              if (access.snapshot == null) {
                if (access.status == PermissionStatus.loading) {
                  return const Center(child: CircularProgressIndicator());
                }
                return Center(
                  child: DashboardFeedback(
                    icon: Icons.lock_outline,
                    message: 'Workspace access could not be verified.',
                    actionLabel: 'Refresh access',
                    onAction: () => PermissionRuntime.instance.refresh(),
                  ),
                );
              }
              return BlocBuilder<DashboardCubit, DashboardState>(
                builder: (context, state) => _DashboardContent(
                  user: user,
                  state: state,
                  onRefresh: _refreshWorkspace,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _DashboardContent extends StatelessWidget {
  final UserModel user;
  final DashboardState state;
  final Future<void> Function() onRefresh;
  const _DashboardContent({
    required this.user,
    required this.state,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final loaded = state is DashboardLoaded ? state as DashboardLoaded : null;
    final refreshing = loaded?.isRefreshing ?? (state is! DashboardError);
    final error = state is DashboardError
        ? (state as DashboardError).message
        : null;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth <= 760;
        return RefreshIndicator(
          onRefresh: onRefresh,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              compact ? 12 : 28,
              compact ? 12 : 24,
              compact ? 12 : 28,
              compact ? 18 : 28,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _OverviewHeading(
                  name: user.name,
                  companyName: user.companyName,
                  refreshing: refreshing,
                  partial:
                      error != null ||
                      loaded?.isFromCache == true ||
                      loaded?.data.hasProjectsError == true ||
                      loaded?.data.hasTeamError == true ||
                      loaded?.data.counts.hasError == true,
                  onRefresh: onRefresh,
                ),
                SizedBox(height: compact ? 10 : 20),
                if (refreshing) const LinearProgressIndicator(minHeight: 2),
                if (error != null)
                  DashboardFeedback(
                    icon: Icons.cloud_off_outlined,
                    message: error,
                    actionLabel: 'Try again',
                    onAction: onRefresh,
                  ),
                if (loaded?.isFromCache == true)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      compact
                          ? 'Saved data · Pull down to refresh'
                          : 'Showing saved data · Refresh to update',
                      style: context.appText.bodySmall,
                    ),
                  ),
                if (loaded == null && error == null)
                  const WorkspaceLoadingPlaceholder()
                else
                  WebDashboardOverview(
                    data: loaded?.data,
                    refreshing: refreshing,
                    allows: PermissionRuntime.instance.cubit.allows,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _OverviewHeading extends StatelessWidget {
  final String name;
  final String? companyName;
  final bool refreshing, partial;
  final Future<void> Function() onRefresh;

  const _OverviewHeading({
    required this.name,
    required this.companyName,
    required this.refreshing,
    required this.partial,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final tone = refreshing || partial ? colors.textSecondary : colors.success;
    final status = refreshing
        ? 'Refreshing…'
        : partial
        ? 'Some data is unavailable'
        : 'Up to date';
    final heading = DashboardHeader(
      name: name,
      companyName: companyName,
      allows: PermissionRuntime.instance.cubit.allows,
    );
    final actions = Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.border),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                partial ? Icons.info_outline : Icons.circle,
                size: partial ? 15 : 8,
                color: tone,
              ),
              const SizedBox(width: 7),
              Text(
                status,
                style: context.appText.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        OutlinedButton.icon(
          onPressed: refreshing ? null : onRefresh,
          icon: const Icon(Icons.refresh, size: 17),
          label: Text(refreshing ? 'Updating' : 'Refresh'),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading,
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final title = Text(
              'Workspace at a glance',
              style: context.appText.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            );
            return constraints.maxWidth >= 670
                ? Row(
                    children: [
                      Expanded(child: title),
                      const SizedBox(width: 8),
                      actions,
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [title, const SizedBox(height: 8), actions],
                  );
          },
        ),
      ],
    );
  }
}
