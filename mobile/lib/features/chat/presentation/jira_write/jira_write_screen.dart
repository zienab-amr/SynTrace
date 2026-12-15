import 'dart:async';
import 'package:syntrace/core/services/current_user_service.dart';
import '../../data/jira_write/jira_persistent_preview.dart';
import 'jira_persistent_preview_panel.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/features/projects/presentation/cubit/projects_cubit.dart';
import 'package:syntrace/features/projects/presentation/cubit/projects_state.dart';

import '../../data/jira_write/jira_write_request.dart';
import '../../data/jira_write/jira_write_repository.dart';
import 'jira_preview_card.dart';

class JiraWriteScreen extends StatefulWidget {
  const JiraWriteScreen({super.key});

  @override
  State<JiraWriteScreen> createState() => _JiraWriteScreenState();
}

class _JiraWriteScreenState extends State<JiraWriteScreen> {
  final _repository = JiraWriteRepository();
  final _instruction = TextEditingController();
  final _issue = TextEditingController();
  final _actions = <JiraWriteTarget>[];

  late final _access = PermissionRuntime.instance.cubit.state;

  CacheSessionGuard? _guard;
  CancelToken? _token;

  String? _projectId;
  String? _operation;
  String? _error;
  String? _progress;

  Map<String, dynamic>? _preview;
  JiraPersistentPreview? _persistent;
  JiraWriteRequest? _persistentRequest;
  StreamSubscription<dynamic>? _accessSubscription;

  void _invalidatePreviewAccess() {
    if (!mounted || _allowed) return;

    _token?.cancel();
    _instruction.clear();
    _issue.clear();

    setState(() {
      _preview = null;
      _persistent = null;
      _persistentRequest = null;
      _actions.clear();
      _projectId = null;
      _operation = null;
      _busy = false;
      _error = null;
      _progress = null;
    });
  }

  void _closePersistentPreview() {
    if (!mounted) return;

    setState(() {
      _persistent = null;
      _persistentRequest = null;
      _preview = null;
      _error = null;
    });
  }

  bool _busy = false;

  bool get _allowed =>
      _guard?.isValid == true &&
      identical(_access, PermissionRuntime.instance.cubit.state) &&
      JiraWritePolicy.canOpen(_access.allows);

  @override
  void initState() {
    super.initState();

    final scope = CacheScope.fromCurrentUser();

    if (scope != null) {
      try {
        _guard = CacheSessionGuard.capture(scope);
      } catch (_) {}
    }

    _accessSubscription = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _invalidatePreviewAccess(),
    );

    CurrentUserService.instance.userNotifier.addListener(
      _invalidatePreviewAccess,
    );

    context.read<ProjectsCubit>().loadProjects();
  }

  @override
  void dispose() {
    _accessSubscription?.cancel();

    CurrentUserService.instance.userNotifier.removeListener(
      _invalidatePreviewAccess,
    );

    _persistent = null;
    _persistentRequest = null;
    _token?.cancel();
    _instruction.dispose();
    _issue.dispose();
    _actions.clear();
    _preview = null;
    super.dispose();
  }

  void _addAction() {
    if (!_allowed || _busy || _operation == null || _projectId == null) {
      return;
    }

    try {
      final target = JiraWriteTarget(
        operation: _operation!,
        issueKey: _operation == 'create'
            ? null
            : _issue.text.trim().toUpperCase(),
      );

      final next = [..._actions, target];

      if (!JiraWritePolicy.canProposePlan(next, _access.allows)) {
        throw const FormatException(
          'Action limit reached or bulk permission unavailable.',
        );
      }

      setState(() {
        _actions.add(target);
        _issue.clear();
        _preview = null;
        _error = null;
      });
    } catch (error) {
      setState(() {
        _error = error is FormatException
            ? error.message.toString()
            : 'Invalid Jira action.';
      });
    }
  }

  Future<void> _generate() async {
    if (!_allowed || _busy || _projectId == null) return;

    final projects = context.read<ProjectsCubit>().state;

    if (projects is! ProjectsLoaded ||
        !projects.projects.any((p) => p.id == _projectId)) {
      setState(() {
        _preview = null;
        _error = 'Select a currently available project.';
      });
      return;
    }

    final token = CancelToken();
    _token?.cancel();
    _token = token;

    bool valid() =>
        mounted && _allowed && identical(_token, token) && !token.isCancelled;

    setState(() {
      _busy = true;
      _preview = null;
      _error = null;
      _progress = 'Checking Jira authorization...';
    });

    try {
      final request = JiraWriteRequest(
        projectId: _projectId!,
        instruction: _instruction.text,
        actions: _actions,
      );

      await _repository.check(request, token);

      if (!valid()) return;

      setState(() {
        _progress = 'Jarvis is preparing your preview...';
      });

      final preview = await _repository.preview(request, token);

      if (!valid()) return;

      final persistent =
          preview['status'] == 'preview' && preview['persisted'] == true
          ? JiraPersistentPreview.fromJson(preview)
          : null;

      setState(() {
        _persistent = persistent;
        _persistentRequest = persistent == null ? null : request;
        _preview = persistent == null ? preview : null;
      });
    } catch (error) {
      if (!valid()) return;

      setState(() {
        _preview = null;
        _error = error is JiraWriteFailure
            ? error.message
            : error is FormatException
            ? error.message.toString()
            : 'Unable to prepare a Jira preview.';
      });
    } finally {
      if (valid()) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  void _cancel() {
    _token?.cancel();

    setState(() {
      _busy = false;
      _progress = null;
      _preview = null;
      _error = 'Request cancelled locally. No execution was requested.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Jira Write Mode')),
      body: PermissionDetailBoundary(
        access: _access,
        child: !_allowed
            ? const Center(child: Text('Jira write access is unavailable.'))
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 850),
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: colors.primaryContainer,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.auto_awesome,
                              color: colors.onPrimaryContainer,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Plan changes with Jarvis',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Prepare Jira changes for review. '
                              'Execution is currently disabled.',
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      if (_persistent != null && _persistentRequest != null)
                        JiraPersistentPreviewPanel(
                          key: ValueKey(_persistent!.id),
                          initialPreview: _persistent!,
                          request: _persistentRequest!,
                          onClosed: _closePersistentPreview,
                        )
                      else ...[
                        BlocBuilder<ProjectsCubit, ProjectsState>(
                          builder: (context, state) {
                            if (state is! ProjectsLoaded) {
                              return TextButton.icon(
                                onPressed: _busy
                                    ? null
                                    : () => context
                                          .read<ProjectsCubit>()
                                          .loadProjects(),
                                icon: const Icon(Icons.refresh),
                                label: const Text('Load projects'),
                              );
                            }

                            if (state.projects.isEmpty) {
                              return const Text(
                                'No authorized projects available.',
                              );
                            }

                            return DropdownButtonFormField<String>(
                              key: ValueKey(_projectId),
                              initialValue:
                                  state.projects.any((p) => p.id == _projectId)
                                  ? _projectId
                                  : null,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Project',
                                prefixIcon: Icon(Icons.folder_outlined),
                              ),
                              items: [
                                for (final project in state.projects)
                                  DropdownMenuItem(
                                    value: project.id,
                                    child: Text(
                                      project.name,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: _busy
                                  ? null
                                  : (value) {
                                      setState(() {
                                        _projectId = value;
                                        _actions.clear();
                                        _issue.clear();
                                        _instruction.clear();
                                        _preview = null;
                                        _error = null;
                                      });
                                    },
                            );
                          },
                        ),
                        const SizedBox(height: 20),
                        Text(
                          'Choose an operation',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final operation
                                in JiraWritePolicy.permissions.keys)
                              if (JiraWritePolicy.canPropose(
                                operation,
                                _access.allows,
                              ))
                                ChoiceChip(
                                  label: Text(operation),
                                  selected: _operation == operation,
                                  onSelected: _busy
                                      ? null
                                      : (_) {
                                          setState(() {
                                            _operation = operation;
                                            _issue.clear();
                                          });
                                        },
                                ),
                          ],
                        ),
                        if (_operation != null && _operation != 'create') ...[
                          const SizedBox(height: 12),
                          TextField(
                            controller: _issue,
                            enabled: !_busy,
                            maxLength: 64,
                            textCapitalization: TextCapitalization.characters,
                            decoration: const InputDecoration(
                              labelText: 'Exact Jira issue key',
                              hintText: 'PROJECT-123',
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed:
                              _busy || _operation == null || _projectId == null
                              ? null
                              : _addAction,
                          icon: const Icon(Icons.add),
                          label: const Text('Add action'),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Selected actions (${_actions.length}/20)',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        for (var i = 0; i < _actions.length; i++)
                          ListTile(
                            leading: Icon(
                              _actions[i].operation == 'delete'
                                  ? Icons.delete_outline
                                  : Icons.assignment_outlined,
                            ),
                            title: Text(_actions[i].operation),
                            subtitle: Text(_actions[i].issueKey ?? 'New issue'),
                            trailing: IconButton(
                              tooltip: 'Remove action',
                              onPressed: _busy
                                  ? null
                                  : () {
                                      setState(() {
                                        _actions.removeAt(i);
                                        _preview = null;
                                      });
                                    },
                              icon: const Icon(Icons.close),
                            ),
                          ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _instruction,
                          enabled: !_busy,
                          minLines: 3,
                          maxLines: 6,
                          maxLength: 2000,
                          onChanged: (_) {
                            if (_preview != null) {
                              setState(() => _preview = null);
                            }
                          },
                          decoration: const InputDecoration(
                            labelText: 'Instructions for Jarvis',
                            hintText: 'Describe the proposed changes...',
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_busy) ...[
                          const LinearProgressIndicator(),
                          const SizedBox(height: 8),
                          Text(_progress ?? 'Preparing preview...'),
                          TextButton(
                            onPressed: _cancel,
                            child: const Text('Cancel request'),
                          ),
                        ] else
                          FilledButton.icon(
                            onPressed: _projectId == null || _actions.isEmpty
                                ? null
                                : _generate,
                            icon: const Icon(Icons.auto_awesome),
                            label: const Text('Generate preview'),
                          ),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Text(_error!, style: TextStyle(color: colors.error)),
                        ],
                        if (_preview != null) ...[
                          const SizedBox(height: 20),
                          JiraPreviewCard(preview: _preview!),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
