import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/features/settings/presentation/cubit/jira/jira_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/jira/jira_state.dart';

class JiraCallbackScreen extends StatefulWidget {
  final String status;
  final String? pendingId;

  const JiraCallbackScreen({super.key, required this.status, this.pendingId});

  @override
  State<JiraCallbackScreen> createState() => _JiraCallbackScreenState();
}

class _JiraCallbackScreenState extends State<JiraCallbackScreen> {
  bool _navigated = false;
  bool _dialogOpen = false;
  String? _failure;
  CacheSessionGuard? _interruptedSelection;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final ready = await PermissionRuntime.instance.ensureReady();
      if (!mounted) return;
      if (!ready) {
        _showFailure(
          'Could not verify access. Return to settings and start the connection again.',
        );
        return;
      }
      final cubit = context.read<JiraCubit>();
      await cubit.handleJiraCallback(widget.status, widget.pendingId);
      if (mounted) _finishOperation(cubit);
    });
  }

  void _showFailure(String message) {
    if (!mounted || _navigated) return;
    setState(() => _failure = message);
  }

  void _selectionInterrupted(CacheSessionGuard guard) {
    if (!mounted || _navigated) return;
    setState(() {
      _interruptedSelection = guard;
      _failure =
          'Access changed during selection. Verify access and reload the choices.';
    });
  }

  Future<void> _reloadChoices() async {
    final previous = _interruptedSelection;
    if (previous == null || !mounted || _navigated) return;
    bool sameSession() => CacheSession.instance.isValid(
      scope: previous.scope,
      generation: previous.generation,
    );
    setState(() {
      _interruptedSelection = null;
      _failure = null;
    });
    if (!sameSession() ||
        !await PermissionRuntime.instance.ensureReady() ||
        !sameSession()) {
      _showFailure(
        'Access could not be verified. Start a new connection from settings.',
      );
      return;
    }
    if (!mounted || _navigated) return;
    final cubit = context.read<JiraCubit>();
    if (!cubit.canConnect) {
      _showFailure('You no longer have permission to connect this provider.');
      return;
    }
    await cubit.handleJiraCallback(widget.status, widget.pendingId);
    if (mounted) _finishOperation(cubit);
  }

  void _finishOperation(JiraCubit cubit) {
    if (!mounted || _navigated || cubit.isClosed || _failure != null) return;
    final state = cubit.state;
    if (state is JiraSiteSelectionRequired) return;
    if (state is JiraConnectionCompleted) {
      _goToSettings();
    } else if (state is JiraError) {
      _showFailure(state.message);
    } else {
      _showFailure(
        'Connection could not be verified. Return to settings, refresh the status, and reconnect if needed.',
      );
    }
  }

  void _goToSettings() {
    if (_navigated || !mounted) return;
    _navigated = true;
    context.go('${AppRoutes.settings}?tab=integrations');
  }

  String _siteName(Map<String, dynamic> s) =>
      (s['name'] ??
              s['siteName'] ??
              s['displayName'] ??
              s['url'] ??
              s['siteUrl'] ??
              'Jira Site')
          .toString();

  String _siteId(Map<String, dynamic> s) =>
      (s['id'] ?? s['cloudId'] ?? s['siteId'] ?? s['value'] ?? '').toString();

  void _showSitesDialog(JiraSiteSelectionRequired state) {
    if (_dialogOpen) return;
    final scope = CacheScope.fromCurrentUser();
    if (scope == null) {
      _showFailure(
        'Access could not be verified. Return to settings and reconnect.',
      );
      return;
    }
    final guard = CacheSessionGuard.capture(scope);
    final access = PermissionRuntime.instance.cubit.state;
    if (access.snapshot == null) {
      _showFailure(
        'Access could not be verified. Return to settings and reconnect.',
      );
      return;
    }
    _dialogOpen = true;
    var submitting = false;

    final cubit = context.read<JiraCubit>();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return PermissionDetailBoundary(
          access: access,
          child: AlertDialog(
            actions: [
              TextButton(
                onPressed: () {
                  _dialogOpen = false;
                  Navigator.of(dialogContext).pop();
                  _goToSettings();
                },
                child: const Text('Cancel'),
              ),
            ],
            title: const Text('Select Jira Site'),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: state.sites.length,
                itemBuilder: (context, index) {
                  final site = state.sites[index];
                  final siteId = _siteId(site);

                  return ListTile(
                    leading: const Icon(Icons.language),
                    title: Text(_siteName(site)),
                    onTap: () async {
                      if (submitting) return;
                      submitting = true;
                      _dialogOpen = false;
                      Navigator.pop(dialogContext);
                      if (!mounted || cubit.isClosed) return;
                      if (!guard.isValid ||
                          !identical(
                            PermissionRuntime.instance.cubit.state,
                            access,
                          )) {
                        _selectionInterrupted(guard);
                        return;
                      }
                      await cubit.completeJiraConnection(
                        state.pendingId,
                        siteId,
                      );
                      if (mounted) _finishOperation(cubit);
                    },
                  );
                },
              ),
            ),
          ),
        );
      },
    ).whenComplete(() {
      if (_dialogOpen && mounted) {
        _dialogOpen = false;
        if (!guard.isValid ||
            !identical(PermissionRuntime.instance.cubit.state, access)) {
          _selectionInterrupted(guard);
        } else {
          _showFailure(
            'Selection closed. Start a new connection from settings.',
          );
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<JiraCubit, JiraState>(
      listener: (context, state) {
        if (state is JiraSiteSelectionRequired) {
          _showSitesDialog(state);
        } else if (state is JiraError) {
          _showFailure(state.message);
        }
      },
      child: Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_failure == null) const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  _failure ?? 'Verifying integration…',
                  textAlign: TextAlign.center,
                ),
              ),
              if (_interruptedSelection != null)
                TextButton(
                  onPressed: _reloadChoices,
                  child: const Text('Verify access and reload choices'),
                ),
              TextButton(
                onPressed: _goToSettings,
                child: const Text('Return to settings'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
