import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/features/settings/data/models/github_model.dart';
import 'package:syntrace/features/settings/presentation/cubit/github/github_cubit.dart';
import 'package:syntrace/features/settings/presentation/cubit/github/github_state.dart';

class GitHubCallbackScreen extends StatefulWidget {
  final String status;
  final String? completionId;

  const GitHubCallbackScreen({
    super.key,
    required this.status,
    this.completionId,
  });

  @override
  State<GitHubCallbackScreen> createState() => _GitHubCallbackScreenState();
}

class _GitHubCallbackScreenState extends State<GitHubCallbackScreen> {
  bool _dialogOpen = false;
  bool _navigated = false;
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
      final cubit = context.read<GitHubCubit>();
      await cubit.handleGitHubCallback(widget.status, widget.completionId);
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
    final cubit = context.read<GitHubCubit>();
    if (!cubit.canConnect) {
      _showFailure('You no longer have permission to connect this provider.');
      return;
    }
    await cubit.handleGitHubCallback(widget.status, widget.completionId);
    if (mounted) _finishOperation(cubit);
  }

  void _finishOperation(GitHubCubit cubit) {
    if (!mounted || _navigated || cubit.isClosed || _failure != null) return;
    final state = cubit.state;
    if (state is GitHubInstallationSelectionRequired ||
        state is GitHubApprovalPending) {
      return;
    }
    if (state is GitHubConnectionCompleted) {
      _goToSettings();
    } else if (state is GitHubError) {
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

  void _showInstallations(GitHubInstallationSelectionRequired state) {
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
    final cubit = context.read<GitHubCubit>();

    showDialog<void>(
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
            title: const Text('Select GitHub installation'),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: state.installations.length,
                itemBuilder: (context, index) {
                  final installation = state.installations[index];
                  return ListTile(
                    leading: const Icon(Icons.code),
                    title: Text(installation.accountLogin),
                    subtitle: Text(_subtitle(installation)),
                    onTap: () async {
                      if (submitting) return;
                      submitting = true;
                      _dialogOpen = false;
                      Navigator.of(dialogContext).pop();
                      if (!mounted || cubit.isClosed) return;
                      if (!guard.isValid ||
                          !identical(
                            PermissionRuntime.instance.cubit.state,
                            access,
                          )) {
                        _selectionInterrupted(guard);
                        return;
                      }
                      await cubit.completeGitHubConnection(
                        state.completionId,
                        installation.installationId,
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

  String _subtitle(GitHubInstallationOption installation) {
    final type = installation.accountType.isEmpty
        ? 'GitHub account'
        : installation.accountType;
    final count = installation.repositoryCount;
    return count == null ? type : '$type · $count repositories';
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<GitHubCubit, GitHubState>(
      listener: (context, state) {
        if (state is GitHubInstallationSelectionRequired) {
          _showInstallations(state);
        } else if (state is GitHubApprovalPending) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(state.message)));
          _goToSettings();
        } else if (state is GitHubError) {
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
