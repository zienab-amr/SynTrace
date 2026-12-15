import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/network/api_client.dart';

// Presentation only. The server's Admin role and authorization stay unchanged.
String workspaceRoleLabel(String role) =>
    role.trim().toLowerCase() == 'admin' ? 'Organization Manager' : role;

class WorkspaceAccessSummary extends StatefulWidget {
  const WorkspaceAccessSummary({super.key, required this.user});

  final UserModel user;

  @override
  State<WorkspaceAccessSummary> createState() => _WorkspaceAccessSummaryState();
}

class _WorkspaceAccessSummaryState extends State<WorkspaceAccessSummary> {
  late Future<List<String>> _permissions;
  CacheSessionGuard? _guard;

  @override
  void initState() {
    super.initState();
    _permissions = _load();
  }

  Future<List<String>> _load() async {
    final scope = CacheScope.fromCurrentUser();
    if (scope == null) throw StateError('Sign in again.');
    final guard = CacheSessionGuard.capture(scope);
    _guard = guard;
    final response = await ApiClient.instance.get(
      '/meetings/permissions',
      options: Options(extra: {
        'auth_generation': guard.generation,
        'allow_retry': false,
      }),
    );
    guard.ensureValid();
    final data = response.data;
    if (response.statusCode != 200 || data is! Map) {
      throw const FormatException('Permissions unavailable.');
    }
    final grants = data['permissions'];
    if (grants is! List || grants.any((grant) => grant is! String)) {
      throw const FormatException('Invalid permissions response.');
    }
    return grants.cast<String>().toSet().toList()..sort();
  }

  static const _meetingLabels = {
    'Meetings.Create': 'Create meetings',
    'Meetings.ReadPending': 'Read meetings awaiting review',
    'Meetings.ReadApproved': 'Read approved meetings',
    'Meetings.UseAgent': 'Use meeting assistant',
    'Meetings.ManageLiveSessions': 'Manage live meetings',
    'Meetings.Approve': 'Approve meeting content',
    'Meetings.Edit': 'Edit meeting content',
    'Meetings.Delete': 'Delete meetings',
    'Meetings.ExportPdf': 'Export meeting PDF',
    'Meetings.PublishJiraTasks': 'Publish Jira tasks',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Workspace access', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        if (widget.user.isAdmin) ...[
          const _AccessRow('Manage employees and workspace roles'),
          const _AccessRow('Manage organization Jira and GitHub connections'),
          const _AccessRow('Create and update clients'),
        ],
        const _AccessRow('Manage personal Jira and GitHub accounts'),
        const SizedBox(height: 8),
        Text(
          'Role-based overview. Project access and provider access are checked by the server.',
          style: theme.textTheme.bodySmall,
        ),
        const Divider(height: 28),
        Row(
          children: [
            Expanded(child: Text('Meeting permissions', style: theme.textTheme.titleSmall)),
            IconButton(
              tooltip: 'Refresh meeting permissions',
              onPressed: () => setState(() {
                _permissions = _load();
              }),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        FutureBuilder<List<String>>(
          future: _permissions,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snapshot.hasError || _guard?.isValid != true || !snapshot.hasData) {
              return const Text('Unable to verify meeting permissions. Refresh to retry.');
            }
            final grants = snapshot.data!;
            if (grants.isEmpty) return const Text('No meeting permissions granted.');
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final grant in grants) _AccessRow(_meetingLabels[grant] ?? grant),
                const SizedBox(height: 8),
                Text('Feature availability may vary by deployment.', style: theme.textTheme.bodySmall),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _AccessRow extends StatelessWidget {
  const _AccessRow(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.check_circle_outline, size: 18, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(child: Text(label)),
      ],
    ),
  );
}
