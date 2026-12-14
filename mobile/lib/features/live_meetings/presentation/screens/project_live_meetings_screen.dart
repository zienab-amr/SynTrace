import '../controllers/meeting_access_controller.dart';
import 'package:syntrace/shared/widgets/workspace_status_view.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';

import '../../data/models/live_meeting_room.dart';
import '../../data/repositories/live_meeting_repository.dart';
import 'meeting_lobby_screen.dart';

class ProjectLiveMeetingsScreen extends StatefulWidget {
  const ProjectLiveMeetingsScreen({super.key, required this.projectId});

  final String projectId;

  @override
  State<ProjectLiveMeetingsScreen> createState() =>
      _ProjectLiveMeetingsScreenState();
}

class _ProjectLiveMeetingsScreenState extends State<ProjectLiveMeetingsScreen> {
  late LiveMeetingRepository _repository;
  final _accessController = MeetingAccessController();
  bool _recovering = false;

  Future<void> _restoreAccess() async {
    if (_recovering || _loading || _creating) return;

    setState(() => _recovering = true);

    try {
      final replacement = await _accessController.recover();

      if (!mounted) {
        replacement?.dispose();
        return;
      }

      if (replacement == null || !_accessController.sameSession) {
        replacement?.dispose();

        setState(() {
          _error = 'Meeting access could not be verified.';
        });

        return;
      }

      _repository.dispose();
      _repository = replacement;

      setState(() {
        _revoked = false;
        _rooms = [];
        _error = null;
      });

      await _load(1);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Unable to restore workspace access.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _recovering = false);
      }
    }
  }

  StreamSubscription<dynamic>? _permissionSubscription;

  List<LiveMeetingRoom> _rooms = [];
  bool _loading = false;
  bool _creating = false;
  bool _revoked = false;
  String? _error;
  String? _pendingTitle;
  String? _requestId;
  int _page = 1;
  int _total = 0;

  bool get _canCreate =>
      PermissionRuntime.instance.cubit.allows('Meetings.Create') &&
      PermissionRuntime.instance.cubit.allows('Meetings.ReadPending') &&
      PermissionRuntime.instance.cubit.allows('Meetings.ManageLiveSessions');

  @override
  void initState() {
    super.initState();

    _repository = LiveMeetingRepository();

    CurrentUserService.instance.userNotifier.addListener(_checkAccess);

    _permissionSubscription = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _checkAccess(),
    );

    _load(1);
  }

  void _checkAccess() {
    if (!mounted || _revoked) return;

    if (!_repository.isCurrent) {
      _repository.dispose();

      setState(() {
        _revoked = true;
        _rooms = [];
        _error = 'Workspace authorization needs to be verified again.';
      });
    }
  }

  Future<void> _load(int page) async {
    if (_loading || _revoked) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final result = await _repository.list(
        projectId: widget.projectId,
        page: page,
      );

      if (!mounted || !_repository.isCurrent) return;

      setState(() {
        _rooms = result['items'] as List<LiveMeetingRoom>;
        _page = result['page'] as int;
        _total = result['totalCount'] as int;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _rooms = [];
        _error = error is LiveMeetingException
            ? error.message
            : 'Unable to load project meetings.';
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _create() async {
    if (_creating || _revoked || !_canCreate) return;

    final controller = TextEditingController(text: _pendingTitle);

    final title = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.video_call_outlined),
        title: const Text('Create live meeting'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 200,
          decoration: const InputDecoration(
            labelText: 'Meeting title',
            hintText: 'Client requirements meeting',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final text = controller.text.trim();

              if (text.isNotEmpty) {
                Navigator.pop(dialogContext, text);
              }
            },
            child: const Text('Create meeting'),
          ),
        ],
      ),
    );

    controller.dispose();

    if (!mounted ||
        title == null ||
        _creating ||
        !_repository.isCurrent ||
        !_canCreate) {
      return;
    }

    if (_pendingTitle != title || _requestId == null) {
      _pendingTitle = title;
      _requestId = const Uuid().v4();
    }

    setState(() => _creating = true);

    try {
      final room = await _repository.create(
        projectId: widget.projectId,
        title: title,
        requestId: _requestId!,
      );

      if (!mounted || !_repository.isCurrent) return;

      _requestId = null;
      _pendingTitle = null;

      await _open(room);
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is LiveMeetingException
                ? error.message
                : 'Meeting creation could not be confirmed.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _creating = false);
      }
    }
  }

  Future<void> _open(LiveMeetingRoom room) async {
    if (_revoked || !_repository.isCurrent) return;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            MeetingLobbyScreen(meetingId: room.id, projectId: widget.projectId),
      ),
    );

    if (mounted && !_revoked) {
      await _load(_page);
    }
  }

  @override
  void dispose() {
    CurrentUserService.instance.userNotifier.removeListener(_checkAccess);

    _permissionSubscription?.cancel();
    _repository.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Live meetings'),
        actions: [
          IconButton(
            tooltip: 'Refresh meetings',
            onPressed: _loading || _recovering
                ? null
                : _revoked
                ? _restoreAccess
                : () => _load(_page),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      floatingActionButton: _canCreate && !_revoked
          ? FloatingActionButton.extended(
              onPressed: _creating ? null : _create,
              icon: const Icon(Icons.video_call_outlined),
              label: Text(_creating ? 'Creating...' : 'New meeting'),
            )
          : null,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: _loading || _recovering
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? WorkspaceStatusView(
                    title: _revoked
                        ? 'Verify workspace access'
                        : 'Unable to load meetings',
                    message: _revoked
                        ? 'Verify your permissions to continue.'
                        : 'Please check your connection and try again.',
                    details: _error,
                    icon: _revoked
                        ? Icons.shield_outlined
                        : Icons.cloud_off_outlined,
                    isError: !_revoked,
                    actionLabel: _revoked ? 'Restore access' : 'Try again',
                    onRetry: _revoked
                        ? (_accessController.sameSession
                              ? _restoreAccess
                              : null)
                        : () => _load(_page),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
                    children: [
                      Text(
                        'Meet. Understand. Deliver.',
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Connect conversations to your '
                        'engineering workspace.',
                      ),
                      const SizedBox(height: 20),
                      if (_rooms.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(36),
                          child: Center(child: Text('No live meetings yet.')),
                        ),
                      for (final room in _rooms)
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            leading: CircleAvatar(
                              child: Icon(
                                room.isActive
                                    ? Icons.videocam
                                    : Icons.event_outlined,
                              ),
                            ),
                            title: Text(room.title),
                            subtitle: Text(
                              '${room.status.name} - '
                              '${room.processingStatus.name}',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _open(room),
                          ),
                        ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            onPressed: _page > 1
                                ? () => _load(_page - 1)
                                : null,
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Flexible(
                            child: Text('Page $_page - $_total meetings'),
                          ),
                          IconButton(
                            onPressed: _page * 20 < _total
                                ? () => _load(_page + 1)
                                : null,
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
