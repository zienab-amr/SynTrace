import 'package:material_ui/material_ui.dart';
import '../../data/models/employee_model.dart';
import '../../data/models/employee_update_request.dart';

class EmployeeEditDialog extends StatefulWidget {
  const EmployeeEditDialog({super.key, required this.employee});
  final EmployeeModel employee;
  @override
  State<EmployeeEditDialog> createState() => _EmployeeEditDialogState();
}

class _EmployeeEditDialogState extends State<EmployeeEditDialog> {
  final _form = GlobalKey<FormState>();
  late final _first = TextEditingController(text: widget.employee.firstName);
  late final _last = TextEditingController(text: widget.employee.lastName);
  late final _phone = TextEditingController(
    text: widget.employee.phoneNumber ?? '',
  );

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    final result = EmployeeUpdateRequest(
      employeeId: widget.employee.id,
      firstName: _first.text,
      lastName: _last.text,
      phoneNumber: _phone.text,
    );
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    String? requiredName(String? value) =>
        value == null || value.trim().isEmpty ? 'Required' : null;
    return AlertDialog(
      scrollable: true,
      title: const Text('Edit member'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _first,
                maxLength: 100,
                validator: requiredName,
                decoration: const InputDecoration(labelText: 'First name'),
              ),
              TextFormField(
                controller: _last,
                maxLength: 100,
                validator: requiredName,
                decoration: const InputDecoration(labelText: 'Last name'),
              ),
              TextFormField(
                controller: _phone,
                maxLength: 40,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Phone number'),
              ),
              const SizedBox(height: 8),
              Text(
                widget.employee.email,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const Text('Email changes require separate verification.'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Save changes')),
      ],
    );
  }
}
