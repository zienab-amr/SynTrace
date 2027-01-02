import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../cubit/github/github_cubit.dart';
import '../../cubit/github/github_state.dart';
import '../../../data/models/integration_model.dart';
import '../integration_card.dart';

class GitHubSection extends StatelessWidget {
  const GitHubSection({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<GitHubCubit, GitHubState>(
      listener: (context, state) {
        if (state is GitHubError) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(state.message)));
        }
      },
      builder: (context, state) {
        final cubit = context.read<GitHubCubit>();
        if (state is GitHubLoading) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (!cubit.canReadStatus) {
          return const Text(
            'Connection status is unavailable under your current permissions.',
          );
        }
        final current = cubit.current;
        if (current.isEmpty) {
          return TextButton(
            onPressed: cubit.loadIntegrations,
            child: const Text('Load GitHub status'),
          );
        }
        final integration = current.single;
        final cleanup = cubit.companyCleanupStatus;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IntegrationCard(
              integration: integration,
              onConnect: integration.canModify && cubit.canConnect
                  ? () => cubit.connectGitHub()
                  : null,
              onDisconnect: integration.canModify && cubit.canDisconnect
                  ? cubit.disconnectGitHub
                  : null,
            ),
            if (cubit.usesCompanyConnection &&
                integration.status == IntegrationStatus.connected &&
                !integration.isFromCache)
              const Text(
                'Repository sync is reported per project. AI readiness is unverified.',
              ),
            if (cleanup != null &&
                integration.status != IntegrationStatus.unknown &&
                integration.status != IntegrationStatus.connecting)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '${cleanup.label}${integration.isFromCache ? " (last saved)" : ""}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (cubit.usesCompanyConnection &&
                cubit.canConnect &&
                integration.canModify &&
                integration.status == IntegrationStatus.disconnected)
              TextButton(
                onPressed: () => cubit.connectGitHub(authorizeExisting: true),
                child: const Text('Authorize existing GitHub installation'),
              ),
            if (cleanup?.isPending == true ||
                integration.status == IntegrationStatus.unknown ||
                integration.isFromCache ||
                integration.status == IntegrationStatus.connecting)
              if (MediaQuery.sizeOf(context).width > 760)
                TextButton(
                  onPressed: cubit.refresh,
                  child: const Text('Refresh GitHub status'),
                ),
          ],
        );
      },
    );
  }
}
