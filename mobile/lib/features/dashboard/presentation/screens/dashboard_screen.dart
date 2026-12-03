import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/services/current_user_service.dart';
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
                  onRefresh: context.read<DashboardCubit>().refresh,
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
    final colors = context.appColors;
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
              compact ? 11 : 20,
              compact ? 8 : 16,
              compact ? 11 : 20,
              compact ? 10 : 18,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: compact
                          ? (constraints.maxWidth - 22)
                                .clamp(0.0, double.infinity)
                                .toDouble()
                          : (constraints.maxWidth - 260)
                                .clamp(220.0, 900.0)
                                .toDouble(),
                      child: DashboardHeader(
                        name: user.name,
                        companyName: user.companyName,
                      ),
                    ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(
                          refreshing
                              ? 'Syncing workspace data'
                              : error != null ||
                                    loaded?.isFromCache == true ||
                                    loaded?.data.hasProjectsError == true ||
                                    loaded?.data.hasTeamError == true ||
                                    loaded?.data.counts.hasError == true
                              ? 'Some data is unavailable'
                              : 'Workspace snapshot',
                          style: context.appText.bodySmall?.copyWith(
                            color: colors.textSecondary,
                            fontSize: 11,
                          ),
                        ),
                        if (!compact)
                          OutlinedButton.icon(
                            onPressed: refreshing ? null : onRefresh,
                            icon: const Icon(Icons.refresh, size: 16),
                            label: Text(refreshing ? 'Updating' : 'Refresh'),
                          ),
                      ],
                    ),
                  ],
                ),
                SizedBox(height: compact ? 8 : 13),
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
