import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import '../cubit/github/github_cubit.dart';
import '../cubit/jira/jira_cubit.dart';
import 'integrations/github_section.dart';
import 'integrations/jira_section.dart';

class IntegrationsTab extends StatelessWidget {
  const IntegrationsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final access = context.watch<PermissionCubit>().state;
    return ValueListenableBuilder<UserModel?>(
      valueListenable: CurrentUserService.instance.userNotifier,
      builder: (context, user, _) {
        if (user == null) return const SizedBox.shrink();
        if (access.snapshot == null) {
          return const Center(
            child: Text('Integration access is being verified.'),
          );
        }
        return _ScopedIntegrationList(
          key: ValueKey((user.tenantId, user.id, access.isCompanyAdmin)),
          isAdmin: access.isCompanyAdmin,
        );
      },
    );
  }
}

class _ScopedIntegrationList extends StatefulWidget {
  const _ScopedIntegrationList({super.key, required this.isAdmin});
  final bool isAdmin;

  @override
  State<_ScopedIntegrationList> createState() => _ScopedIntegrationListState();
}

class _ScopedIntegrationListState extends State<_ScopedIntegrationList> {
  JiraCubit? _personalJira;
  GitHubCubit? _personalGitHub;

  @override
  void initState() {
    super.initState();
    // The route already supplies the default role-aware pair. Administrators
    // need a second, explicitly personal pair; employees use the existing pair.
    if (widget.isAdmin) {
      _personalJira = JiraCubit(personalOnly: true)..loadIntegrations();
      _personalGitHub = GitHubCubit(personalOnly: true)..loadIntegrations();
    }
  }

  @override
  void dispose() {
    _personalJira?.close();
    _personalGitHub?.close();
    super.dispose();
  }

  Future<void> _refresh() async {
    await Future.wait([
      context.read<JiraCubit>().refresh(),
      context.read<GitHubCubit>().refresh(),
      if (_personalJira != null) _personalJira!.refresh(),
      if (_personalGitHub != null) _personalGitHub!.refresh(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    const personal = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeading('My Connected Accounts'),
        JiraSection(),
        SizedBox(height: 12),
        GitHubSection(),
      ],
    );
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(4),
        children: [
          if (widget.isAdmin) ...[
            const _SectionHeading('Organization Integrations'),
            const JiraSection(),
            const SizedBox(height: 12),
            const GitHubSection(),
            const Divider(height: 20),
            MultiBlocProvider(
              providers: [
                BlocProvider<JiraCubit>.value(value: _personalJira!),
                BlocProvider<GitHubCubit>.value(value: _personalGitHub!),
              ],
              child: personal,
            ),
          ] else
            personal,
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );
}
