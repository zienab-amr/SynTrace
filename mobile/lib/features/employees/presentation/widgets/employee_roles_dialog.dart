import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/network/api_response.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import '../../data/models/employee_role_set.dart';

String workspaceRoleLabel(String name) =>
    name.trim().toLowerCase() == 'admin' ? 'Organization Manager' : name;

class EmployeeRolesDialog extends StatefulWidget {
  const EmployeeRolesDialog({
    super.key,
    required this.memberName,
    required this.isAuthorized,
    required this.loadAssigned,
    required this.loadAvailable,
    required this.save,
  });

  final String memberName;
  final bool Function() isAuthorized;
  final Future<ApiResponse<EmployeeRoleSet>> Function() loadAssigned;
  final Future<Map<String, String>> Function() loadAvailable;
  final Future<ApiResponse<EmployeeRoleSet>> Function(
    EmployeeRoleSet,
    Set<String>,
  )
  save;

  @override
  State<EmployeeRolesDialog> createState() => _EmployeeRolesDialogState();
}

class _EmployeeRolesDialogState extends State<EmployeeRolesDialog> {
  EmployeeRoleSet? _snapshot;
  Map<String, String> _available = {};
  Set<String> _selected = {};
  String? _notice;
  bool _busy = true;
  bool _denied = false;
  StreamSubscription<dynamic>? _permissions;
  bool get _authorized => mounted && widget.isAuthorized();

  @override
  void initState() {
    super.initState();
    CurrentUserService.instance.userNotifier.addListener(_sessionChanged);
    _permissions = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _sessionChanged(),
    );
    _load();
  }

  @override
  void dispose() {
    _permissions?.cancel();
    CurrentUserService.instance.userNotifier.removeListener(_sessionChanged);
    super.dispose();
  }

  void _sessionChanged() {
    if (!_authorized && mounted) {
      setState(() {
        _snapshot = null;
        _available = {};
        _selected = {};
        _busy = false;
        _denied = true;
        _notice = 'Your session or access has changed. Reopen this page.';
      });
    }
  }

  Future<void> _load({String? notice}) async {
    if (!_authorized) {
      _sessionChanged();
      return;
    }
    setState(() {
      _busy = true;
      _snapshot = null;
      _available = {};
      _selected = {};
      _notice = notice;
    });
    try {
      final assigned = await widget.loadAssigned();
      if (!_authorized) return;
      if (!assigned.success || assigned.data == null) {
        setState(() {
          _notice = assigned.message;
          _denied = assigned.statusCode == 401 || assigned.statusCode == 403;
        });
        return;
      }
      final available = await widget.loadAvailable();
      if (!_authorized) return;
      final snapshot = assigned.data!;
      if (!available.keys.toSet().containsAll(snapshot.roles.keys)) {
        setState(
          () => _notice =
              'Roles changed while loading. Refresh to review the current set.',
        );
        return;
      }
      setState(() {
        _snapshot = snapshot;
        _available = available;
        _selected = snapshot.roles.keys.toSet();
        _denied = false;
      });
    } catch (_) {
      if (_authorized) {
        setState(
          () => _notice =
              'Unable to load available roles. Refresh before editing.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final snapshot = _snapshot;
    if (!_authorized ||
        _busy ||
        _denied ||
        snapshot == null ||
        !snapshot.differsFrom(_selected)) {
      return;
    }
    final selection = Set<String>.of(_selected);
    setState(() {
      _busy = true;
      _notice = null;
    });
    ApiResponse<EmployeeRoleSet> result;
    try {
      result = await widget.save(snapshot, selection);
    } catch (_) {
      if (_authorized) {
        await _load(
          notice:
              'Save not confirmed. Current roles refreshed; review before saving again.',
        );
      }
      return;
    }
    if (!mounted || !_authorized) return;
    if (result.success &&
        result.data != null &&
        !result.data!.differsFrom(selection)) {
      setState(() => _busy = false);
      Navigator.of(context).pop(true);
      return;
    }
    if (result.statusCode == 401 || result.statusCode == 403) {
      setState(() {
        _snapshot = null;
        _selected = {};
        _available = {};
        _busy = false;
        _denied = true;
        _notice = result.message;
      });
      return;
    }
    // Never replay a PUT using a new revision and an old draft.
    // Refresh replaces the selection with the current server set.
    await _load(
      notice: result.statusCode == 409
          ? 'Roles changed or this change conflicts with workspace rules. Review the current roles and select again.'
          : 'Save not confirmed. Review the current roles before trying again.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = _snapshot;
    final changed = snapshot?.differsFrom(_selected) == true;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Manage roles'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_authorized)
                  Text(widget.memberName, style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                const Text(
                  'Choose all roles this member should have. Saving a changed set signs the member out of existing sessions.',
                ),
                if (_busy) ...[
                  const SizedBox(height: 12),
                  const LinearProgressIndicator(),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _notice!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ],
                if (snapshot != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    '${_selected.length} selected',
                    style: theme.textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final id in _selected)
                        Chip(
                          label: Text(workspaceRoleLabel(_available[id] ?? id)),
                        ),
                    ],
                  ),
                  if (_selected.isEmpty)
                    const Text(
                      'No roles selected. Saving removes all assigned roles if the server permits it.',
                    ),
                  const Divider(),
                  for (final role in _available.entries)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(workspaceRoleLabel(role.value)),
                      value: _selected.contains(role.key),
                      onChanged: _busy || _denied || !_authorized
                          ? null
                          : (value) => setState(() {
                              if (value == true) {
                                _selected.add(role.key);
                              } else {
                                _selected.remove(role.key);
                              }
                            }),
                    ),
                  if (_available.isEmpty)
                    const Text('No workspace roles available.'),
                ],
                if (!_busy && !_denied && snapshot == null)
                  TextButton(
                    onPressed: () => _load(),
                    child: const Text('Refresh roles'),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: !_busy && !_denied && changed && _authorized
                ? _save
                : null,
            child: const Text('Save roles'),
          ),
        ],
      ),
    );
  }
}
