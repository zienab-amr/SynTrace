import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import '../../../data/models/knowledge_source_model.dart';

class MeetingFiltersButton extends StatelessWidget {
  final MeetingListFilters filters;
  final ValueChanged<MeetingListFilters>? onChanged;
  const MeetingFiltersButton({
    super.key,
    required this.filters,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: Icon(filters.isActive ? Icons.filter_alt : Icons.filter_alt_outlined),
    label: Text(filters.isActive ? 'Filters active' : 'Filters'),
    onPressed: onChanged == null
        ? null
        : () async {
            final result = await showDialog<MeetingListFilters>(
              context: context,
              builder: (_) => _MeetingFiltersDialog(initial: filters),
            );
            if (context.mounted && result != null) onChanged?.call(result);
          },
  );
}

class _MeetingFiltersDialog extends StatefulWidget {
  final MeetingListFilters initial;
  const _MeetingFiltersDialog({required this.initial});

  @override
  State<_MeetingFiltersDialog> createState() => _MeetingFiltersDialogState();
}

class _MeetingFiltersDialogState extends State<_MeetingFiltersDialog> {
  KnowledgeSourceStatus? _status;
  KnowledgeMeetingMode? _mode;
  KnowledgeMeetingSourceType? _source;
  DateTimeRange? _range;

  @override
  void initState() {
    super.initState();
    _status = widget.initial.status;
    _mode = widget.initial.mode;
    _source = widget.initial.sourceType;
    final from = widget.initial.from?.toLocal();
    final to = widget.initial.toExclusive?.toLocal();
    if (from != null && to != null && from.isBefore(to)) {
      _range = DateTimeRange(
        start: DateTime(from.year, from.month, from.day),
        end: DateTime(to.year, to.month, to.day - 1),
      );
    }
  }

  Future<void> _pickDates() async {
    final selected = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100, 12, 31),
      initialDateRange: _range,
    );
    if (mounted && selected != null) setState(() => _range = selected);
  }

  Widget _field<T>({
    required String label,
    required T? value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> change,
  }) => DropdownButtonFormField<T>(
    initialValue: value,
    isExpanded: true,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
    ),
    hint: const Text('Any'),
    items: [
      DropdownMenuItem<T>(value: null, child: const Text('Any')),
      ...items,
    ],
    onChanged: change,
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Filter meeting notes'),
    content: SingleChildScrollView(
      child: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _field<KnowledgeSourceStatus>(
              label: 'Processing status',
              value: _status,
              items: [
                for (final item in KnowledgeSourceStatus.values)
                  if (item != KnowledgeSourceStatus.unknown)
                    DropdownMenuItem(value: item, child: Text(item.label)),
              ],
              change: (value) => setState(() => _status = value),
            ),
            const SizedBox(height: 16),
            _field<KnowledgeMeetingMode>(
              label: 'Meeting mode',
              value: _mode,
              items: [
                for (final item in KnowledgeMeetingMode.values)
                  DropdownMenuItem(
                    value: item,
                    child: Text(
                      item == KnowledgeMeetingMode.online
                          ? 'Online'
                          : 'In person',
                    ),
                  ),
              ],
              change: (value) => setState(() => _mode = value),
            ),
            const SizedBox(height: 16),
            _field<KnowledgeMeetingSourceType>(
              label: 'Content source',
              value: _source,
              items: [
                for (final item in KnowledgeMeetingSourceType.values)
                  DropdownMenuItem(value: item, child: Text(item.label)),
              ],
              change: (value) => setState(() => _source = value),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _pickDates,
              icon: const Icon(Icons.date_range),
              label: Text(
                _range == null
                    ? 'Any meeting date'
                    : '${DateFormat.yMMMd().format(_range!.start)} - ${DateFormat.yMMMd().format(_range!.end)}',
              ),
            ),
            if (_range != null)
              TextButton(
                onPressed: () => setState(() => _range = null),
                child: const Text('Clear dates'),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, const MeetingListFilters()),
        child: const Text('Clear all'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final range = _range;
          Navigator.pop(
            context,
            MeetingListFilters(
              status: _status,
              mode: _mode,
              sourceType: _source,
              from: range == null
                  ? null
                  : DateTime(
                      range.start.year,
                      range.start.month,
                      range.start.day,
                    ),
              toExclusive: range == null
                  ? null
                  : DateTime(
                      range.end.year,
                      range.end.month,
                      range.end.day + 1,
                    ),
            ),
          );
        },
        child: const Text('Apply'),
      ),
    ],
  );
}
