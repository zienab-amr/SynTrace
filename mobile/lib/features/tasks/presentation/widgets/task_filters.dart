import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';

/// Jira statuses and priorities are configured per organization. Allow exact
/// server-side filter values even when they are not present on the first page.
class TaskFilters extends StatelessWidget {
  const TaskFilters({
    super.key,
    this.statusFilter,
    this.priorityFilter,
    required this.hasActiveFilters,
    required this.onStatusChanged,
    required this.onPriorityChanged,
    required this.onClearAll,
    this.statuses = const [],
    this.priorities = const [],
  });
  final String? statusFilter, priorityFilter;
  final bool hasActiveFilters;
  final ValueChanged<String?> onStatusChanged, onPriorityChanged;
  final VoidCallback onClearAll;
  final List<String> statuses, priorities;

  Future<void> _pick(
    BuildContext context,
    String title,
    String? selected,
    List<String> values,
    ValueChanged<String?> changed,
    int maxLength,
  ) async {
    final access = PermissionRuntime.instance.cubit.state;
    final result = await showDialog<String>(
      context: context,
      builder: (_) => Dialog(
        child: PermissionDetailBoundary(
          access: access,
          child: _FilterDialog(
            title: title,
            selected: selected,
            values: values,
            maxLength: maxLength,
          ),
        ),
      ),
    );
    if (result != null &&
        context.mounted &&
        identical(access, PermissionRuntime.instance.cubit.state) &&
        access.snapshot != null) {
      changed(result.isEmpty ? null : result);
    }
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      FilterChip(
        label: Text(statusFilter ?? 'Status'),
        selected: statusFilter != null,
        onSelected: (_) => _pick(
          context,
          'Filter by status',
          statusFilter,
          statuses,
          onStatusChanged,
          128,
        ),
      ),
      FilterChip(
        label: Text(priorityFilter ?? 'Priority'),
        selected: priorityFilter != null,
        onSelected: (_) => _pick(
          context,
          'Filter by priority',
          priorityFilter,
          priorities,
          onPriorityChanged,
          256,
        ),
      ),
      if (hasActiveFilters)
        ActionChip(label: const Text('Clear filters'), onPressed: onClearAll),
    ],
  );
}

class _FilterDialog extends StatefulWidget {
  const _FilterDialog({
    required this.title,
    required this.selected,
    required this.values,
    required this.maxLength,
  });
  final String title;
  final String? selected;
  final List<String> values;
  final int maxLength;
  @override
  State<_FilterDialog> createState() => _FilterDialogState();
}

class _FilterDialogState extends State<_FilterDialog> {
  late final _controller = TextEditingController(text: widget.selected ?? '');
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420, maxHeight: 520),
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: _controller,
                    maxLength: widget.maxLength,
                    decoration: const InputDecoration(
                      hintText: 'Exact Jira value',
                    ),
                  ),
                  if (widget.values.isNotEmpty) ...[
                    const Text('Values in loaded results'),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final value in widget.values)
                          ActionChip(
                            label: Text(value),
                            onPressed: () => _controller.text = value,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 6,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, ''),
                child: const Text('All'),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(context, _controller.text.trim()),
                child: const Text('Apply'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
