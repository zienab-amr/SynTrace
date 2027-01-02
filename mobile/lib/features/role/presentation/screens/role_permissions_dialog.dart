import '../../data/models/role_delegation_policy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_state.dart';

import '../../data/models/role_permissions.dart';
import '../../data/role_permissions_repository.dart';

/// Generalized successor to the meeting-only editor. Saves one module at a time.
class RolePermissionsDialog extends StatefulWidget {
  const RolePermissionsDialog({
    super.key,
    required this.roleId,
    required this.roleName,
    required this.repository,
  });
  final String roleId;
  final String roleName;
  final RolePermissionsRepository repository;

  @override
  State<RolePermissionsDialog> createState() => _RolePermissionsDialogState();
}

class _RolePermissionsDialogState extends State<RolePermissionsDialog> {
  RolePermissionCatalog? _catalog;
  RolePermissionSnapshot? _snapshot;
  RolePermissionModule? _module;
  Set<String> _selected = {};
  bool _busy = true;
  String? _message;
  int _epoch = 0;
  String _query = '';

  bool _matches(RolePermissionModule module) {
    final query = _query.trim().toLowerCase();
    return query.isEmpty ||
        module == _module && _changed ||
        module.name.toLowerCase().contains(query) ||
        module.permissions.any(
          (permission) =>
              permission.label.toLowerCase().contains(query) ||
              permission.key.toLowerCase().contains(query) ||
              (permission.description?.toLowerCase().contains(query) ?? false),
        );
  }

  bool get _allowed => widget.repository.canManage;
  bool _canChange(
    RolePermissionDefinition permission,
    RolePermissionSnapshot snapshot,
  ) => RoleDelegationPolicy.canChange(
    permission,
    snapshot,
    context.read<PermissionCubit>().state.allows,
  );
  Set<String> _editable(
    RolePermissionModule module,
    RolePermissionSnapshot snapshot,
  ) => {
    for (final permission in module.permissions)
      if (_canChange(permission, snapshot)) permission.key,
  };
  Set<String> get _original =>
      _snapshot?.permissions.intersection(
        _module?.assignableKeys ?? <String>{},
      ) ??
      <String>{};
  bool get _changed =>
      _original.length != _selected.length || !_original.containsAll(_selected);

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _clear() {
    _epoch++;
    _catalog = null;
    _snapshot = null;
    _module = null;
    _selected = {};
    _busy = false;
    _message = null;
  }

  Future<void> _load({String? notice}) async {
    if (!_allowed) return;
    final moduleName = _module?.name;
    final epoch = ++_epoch;
    setState(() {
      _busy = true;
      _snapshot = null;
      _selected = {};
      _message = notice;
    });
    try {
      final catalog = await widget.repository.catalog();
      final snapshot = await widget.repository.load(widget.roleId);
      if (!mounted || epoch != _epoch || !_allowed) return;
      final module = catalog.modules.firstWhere(
        (item) => item.name == moduleName,
        orElse: () => catalog.modules.first,
      );
      setState(() {
        _catalog = catalog;
        _snapshot = snapshot;
        _module = module;
        _selected = snapshot.permissions.intersection(module.assignableKeys);
        _busy = false;
      });
    } catch (error) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _busy = false;
        _message = error is RolePermissionsFailure
            ? error.message
            : 'Could not load the role permissions.';
      });
    }
  }

  void _selectModule(RolePermissionModule? module) {
    if (module == null || _snapshot == null || _busy || _changed || !_allowed) {
      return;
    }
    setState(() {
      _module = module;
      _selected = _snapshot!.permissions.intersection(module.assignableKeys);
      _message = null;
    });
  }

  Future<void> _save() async {
    final snapshot = _snapshot;
    final module = _module;
    if (!_allowed || _busy || !_changed || snapshot == null || module == null) {
      return;
    }
    final epoch = ++_epoch;
    final requested = Set<String>.of(_selected);
    final changedKeys = _original
        .difference(requested)
        .union(requested.difference(_original));
    if (!_editable(module, snapshot).containsAll(changedKeys)) {
      await _load(
        notice: 'Delegation authority changed. Review the refreshed grants.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.repository.saveModule(snapshot, module, requested);
      if (!mounted || epoch != _epoch || !_allowed) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted || epoch != _epoch) return;
      final message = error is RolePermissionsFailure
          ? error.message
          : 'Save not confirmed. Reload before retrying.';
      // Reload on conflict or an ambiguous write outcome; never replay or retain a stale revision.
      if (_allowed) {
        await _load(notice: message);
      } else {
        setState(() {
          _clear();
          _message = message;
        });
      }
    }
  }

  Future<void> _requestClose() async {
    if (_busy && _snapshot != null) return;
    if (_changed && _allowed) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Discard unsaved changes?'),
          content: const Text('Changes in this module have not been saved.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Keep editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      if (!mounted || discard != true) return;
    }
    if (mounted) Navigator.pop(context, false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return BlocConsumer<PermissionCubit, PermissionState>(
      listener: (context, state) {
        if (!_allowed) {
          setState(_clear);
        } else if (_snapshot == null && !_busy) {
          _load();
        }
      },
      builder: (context, state) {
        final allowed = _allowed;
        final snapshot = _snapshot;
        final ready = allowed && !_busy && snapshot != null;
        final saving = _busy && snapshot != null;
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ACCESS CONTROL',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.primary,
                            letterSpacing: .8,
                          ),
                        ),
                        Text(
                          widget.roleName,
                          style: theme.textTheme.titleLarge,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Role permissions',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: saving ? null : _requestClose,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (_busy && allowed) const LinearProgressIndicator(minHeight: 2),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_message!, style: TextStyle(color: colors.error)),
              ),
            Expanded(
              child: !allowed
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          state.status == PermissionStatus.loading
                              ? 'Refreshing your access…'
                              : 'Permission management access is unavailable. Close and refresh your access.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : snapshot == null || _catalog == null
                  ? Center(
                      child: _busy
                          ? const CircularProgressIndicator()
                          : OutlinedButton(
                              onPressed: _load,
                              child: const Text('Reload permissions'),
                            ),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 20),
                      children: [
                        Text(
                          'Choose a module to review access. Saving refreshes workspace access and returns to the role list.',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          enabled: ready,
                          onChanged: (value) => setState(() => _query = value),
                          decoration: const InputDecoration(
                            isDense: true,
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Find a module or permission',
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (!_catalog!.modules.any(_matches))
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('No matching modules.'),
                          ),
                        if (_changed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Unsaved changes in ${_module!.name}. Save or discard before switching modules.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.primary,
                              ),
                            ),
                          ),
                        for (final item in _catalog!.modules.where(_matches))
                          _moduleCard(context, item, snapshot, ready),
                      ],
                    ),
            ),
            if (allowed && snapshot != null && _changed) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton(
                      onPressed: ready
                          ? () => setState(() => _selected = _original)
                          : null,
                      child: const Text('Discard changes'),
                    ),
                    FilledButton(
                      onPressed: ready ? _save : null,
                      child: Text(saving ? 'Saving…' : 'Save module'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
        final compact = MediaQuery.sizeOf(context).width < 760;
        return PopScope(
          canPop: !saving && !_changed,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && !saving) {
              _requestClose();
            }
          },
          child: compact
              ? Dialog.fullscreen(child: SafeArea(child: content))
              : Dialog(
                  insetPadding: const EdgeInsets.all(24),
                  child: SizedBox(
                    width: 820,
                    height: MediaQuery.sizeOf(context).height * .88,
                    child: content,
                  ),
                ),
        );
      },
    );
  }

  Widget _moduleCard(
    BuildContext context,
    RolePermissionModule item,
    RolePermissionSnapshot snapshot,
    bool ready,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = item == _module;
    final granted = item.permissions
        .where(
          (p) => p.assignable && active
              ? _selected.contains(p.key)
              : snapshot.permissions.contains(p.key),
        )
        .length;
    return Card(
      margin: const EdgeInsets.only(bottom: 7),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: active
              ? colors.primary.withValues(alpha: .48)
              : colors.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            dense: true,
            title: Text(item.name, style: theme.textTheme.titleSmall),
            subtitle: Text(
              '$granted of ${item.permissions.length} granted',
              style: theme.textTheme.bodySmall,
            ),
            trailing: Icon(
              active ? Icons.expand_less : Icons.expand_more,
              size: 20,
            ),
            onTap: ready && !_changed
                ? () {
                    if (active) {
                      setState(() {
                        _module = null;
                        _selected = {};
                      });
                    } else {
                      _selectModule(item);
                    }
                  }
                : null,
          ),
          if (active) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: ready && _editable(item, snapshot).isNotEmpty
                        ? () => setState(
                            () => _selected =
                                RoleDelegationPolicy.replaceEditable(
                                  _selected,
                                  _editable(item, snapshot),
                                  select: true,
                                ),
                          )
                        : null,
                    child: const Text('Select all'),
                  ),
                  TextButton(
                    onPressed: ready && _editable(item, snapshot).isNotEmpty
                        ? () => setState(
                            () => _selected =
                                RoleDelegationPolicy.replaceEditable(
                                  _selected,
                                  _editable(item, snapshot),
                                  select: false,
                                ),
                          )
                        : null,
                    child: const Text('Clear all'),
                  ),
                ],
              ),
            ),
            for (final permission in item.permissions)
              CheckboxListTile(
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                title: Text(
                  permission.label,
                  style: theme.textTheme.bodyMedium,
                ),
                subtitle: Text(
                  (permission.description ?? permission.key) +
                      (_canChange(permission, snapshot)
                          ? ''
                          : ' · Locked by delegation or recovery policy'),
                  style: theme.textTheme.bodySmall,
                ),
                secondary: _canChange(permission, snapshot)
                    ? null
                    : const Icon(Icons.lock_outline, size: 17),
                value: permission.assignable
                    ? _selected.contains(permission.key)
                    : snapshot.permissions.contains(permission.key),
                onChanged: ready && _canChange(permission, snapshot)
                    ? (checked) => setState(() {
                        if (checked == true) {
                          _selected.add(permission.key);
                        } else {
                          _selected.remove(permission.key);
                        }
                      })
                    : null,
              ),
          ],
        ],
      ),
    );
  }
}
