import 'package:material_ui/material_ui.dart';
import '../../../../data/models/project_api_model.dart';

class ProjectEditDialog extends StatefulWidget {
  const ProjectEditDialog({super.key, required this.project});
  final ProjectApiModel project;

  @override
  State<ProjectEditDialog> createState() => _ProjectEditDialogState();
}

class _ProjectEditDialogState extends State<ProjectEditDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.project.name);
  late final _description = TextEditingController(
    text: widget.project.description ?? '',
  );
  late ProjectApiStatus? _status =
      widget.project.status == ProjectApiStatus.unknown
      ? null
      : widget.project.status;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit project'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _name,
                maxLength: 200,
                decoration: const InputDecoration(labelText: 'Project name'),
                validator: (value) =>
                    (value?.trim().isEmpty ?? true) ? 'Enter a name' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _description,
                minLines: 2,
                maxLines: 5,
                maxLength: 4000,
                decoration: const InputDecoration(labelText: 'Description'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<ProjectApiStatus>(
                initialValue: _status,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Status'),
                items: [
                  for (final status in ProjectApiStatus.values)
                    if (status != ProjectApiStatus.unknown)
                      DropdownMenuItem(
                        value: status,
                        child: Text(status.label),
                      ),
                ],
                onChanged: (value) => setState(() => _status = value),
                validator: (value) => value == null ? 'Select a status' : null,
              ),
              const SizedBox(height: 16),
              const Text(
                'Project members are managed in the Team members section.',
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState?.validate() != true || _status == null) return;
          final description = _description.text.trim();
          Navigator.pop(context, (
            name: _name.text.trim(),
            description: description.isEmpty ? null : description,
            status: _status!,
          ));
        },
        child: const Text('Save changes'),
      ),
    ],
  );
}
