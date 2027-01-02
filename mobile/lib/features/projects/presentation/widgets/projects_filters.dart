import 'package:material_ui/material_ui.dart';

import '../../data/models/project_api_model.dart';

class ProjectStatusFilter extends StatelessWidget {
  final ProjectApiStatus? selectedStatus;
  final ValueChanged<ProjectApiStatus?> onChanged;

  const ProjectStatusFilter({
    super.key,
    required this.selectedStatus,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final statuses = ProjectApiStatus.values.where(
      (status) => status != ProjectApiStatus.unknown,
    );

    if (MediaQuery.sizeOf(context).width > 760) {
      return DropdownButtonFormField<ProjectApiStatus>(
        key: ValueKey(selectedStatus),
        initialValue: selectedStatus,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'Lifecycle status',
          isDense: true,
        ),
        items: [
          const DropdownMenuItem<ProjectApiStatus>(
            value: null,
            child: Text('All statuses'),
          ),
          for (final status in statuses)
            DropdownMenuItem(value: status, child: Text(status.label)),
        ],
        onChanged: onChanged,
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _buildChip(
            context,
            label: 'All projects',
            selected: selectedStatus == null,
            onTap: () => onChanged(null),
          ),
          for (final status in statuses) ...[
            const SizedBox(width: 5),
            _buildChip(
              context,
              label: status.label,
              selected: selectedStatus == status,
              onTap: () => onChanged(status),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;

    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      labelPadding: const EdgeInsets.symmetric(horizontal: 2),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      onSelected: (_) => onTap(),
      selectedColor: scheme.primaryContainer,
      backgroundColor: scheme.surface,
      side: BorderSide(
        color: selected
            ? scheme.primary.withValues(alpha: 0.35)
            : scheme.outlineVariant,
      ),
      labelStyle: TextStyle(
        color: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
        fontSize: 11,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    );
  }
}

class ClientFilterSheet extends StatefulWidget {
  const ClientFilterSheet({
    super.key,
    required this.clients,
    required this.selectedId,
    required this.onSelect,
  });
  final Map<String, String> clients;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  State<ClientFilterSheet> createState() => _ClientFilterSheetState();
}

class _ClientFilterSheetState extends State<ClientFilterSheet> {
  String _term = '';
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matches = widget.clients.entries.where((client) =>
        _term.isEmpty || client.value.toLowerCase().contains(_term)
    ).toList(growable: false);
    final colors = Theme.of(context).colorScheme;
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
      itemCount: matches.isEmpty ? 3 : matches.length + 2,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            children: [
              Row(
                children: [
                  Expanded(child: Text('Filter by client',
                    style: Theme.of(context).textTheme.titleMedium)),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.maybePop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              TextField(
                controller: _field,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search clients',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _term.isEmpty ? null : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _field.clear();
                      setState(() => _term = '');
                    },
                  ),
                ),
                onChanged: (value) {
                  final term = value.trim().toLowerCase();
                  if (term != _term) setState(() => _term = term);
                },
              ),
              const SizedBox(height: 8),
            ],
          );
        }
        if (i == 2 && matches.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Text('No matching clients'),
          );
        }
        final entry = i == 1 ? null : matches[i - 2];
        final selected = widget.selectedId == entry?.key;
        return ListTile(
          key: ValueKey(entry?.key ?? ''),
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          selectedTileColor: colors.primary.withValues(alpha: .1),
          selected: selected,
          leading: Icon(entry == null ? Icons.groups_outlined : Icons.business_outlined),
          title: Text(entry?.value ?? 'All clients', maxLines: 2,
            overflow: TextOverflow.ellipsis),
          trailing: selected ? const Icon(Icons.check_rounded) : null,
          onTap: () => widget.onSelect(entry?.key ?? ''),
        );
      },
    );
  }
}
