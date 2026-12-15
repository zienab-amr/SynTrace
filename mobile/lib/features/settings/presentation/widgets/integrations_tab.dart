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
          key: ValueKey((
            user.tenantId,
            user.id,
            (access.allows('Jira.ManageCompanyConnection') ||
                access.allows('Jira.Sync')),
            access.allows('GitHub.ManageCompanyConnection'),
          )),
          companyJira:
              (access.allows('Jira.ManageCompanyConnection') ||
              access.allows('Jira.Sync')),
          companyGitHub: access.allows('GitHub.ManageCompanyConnection'),
        );
      },
    );
  }
}

class _ScopedIntegrationList extends StatefulWidget {
  const _ScopedIntegrationList({
    super.key,
    required this.companyJira,
    required this.companyGitHub,
  });
  final bool companyJira, companyGitHub;
  bool get hasCompany => companyJira || companyGitHub;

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
    if (widget.companyJira) {
      _personalJira = JiraCubit(personalOnly: true)..loadIntegrations();
    }
    if (widget.companyGitHub) {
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
        _SectionHeading(
          'My Connected Accounts',
          description:
              'Personal authorization for your own Jira and GitHub accounts. Organization connections are managed separately.',
          icon: Icons.person_outline_rounded,
        ),
        _ProviderGrid(jira: true, github: true),
      ],
    );
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(4),
        children: [
          if (widget.hasCompany) ...[
            const _SectionHeading(
              'Organization Integrations',
              description:
                  'Shared workspace connections. Connection status does not confirm synchronization or AI data readiness.',
              icon: Icons.business_outlined,
            ),
            _ProviderGrid(
              jira: widget.companyJira,
              github: widget.companyGitHub,
            ),
            const Divider(height: 20),
            MultiBlocProvider(
              providers: [
                if (_personalJira != null)
                  BlocProvider<JiraCubit>.value(value: _personalJira!),
                if (_personalGitHub != null)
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

class _ProviderGrid extends StatelessWidget {
  const _ProviderGrid({required this.jira, required this.github});
  final bool jira, github;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final columns =
          jira &&
          github &&
          bounds.maxWidth >= 850 &&
          MediaQuery.textScalerOf(context).scale(1) < 1.4;
      final width = columns ? (bounds.maxWidth - 16) / 2 : bounds.maxWidth;
      return Wrap(
        spacing: 16,
        runSpacing: 12,
        children: [
          if (jira) SizedBox(width: width, child: const JiraSection()),
          if (github) SizedBox(width: width, child: const GitHubSection()),
        ],
      );
    },
  );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(
    this.title, {
    required this.description,
    required this.icon,
  });
  final String title, description;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.primaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: colors.onPrimaryContainer, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
