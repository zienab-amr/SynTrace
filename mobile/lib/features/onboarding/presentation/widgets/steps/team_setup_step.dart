import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/features/role/data/roles_repository.dart';
import 'package:syntrace/features/role/data/models/role_model.dart';
import 'package:syntrace/core/network/api_response.dart';
import 'package:syntrace/core/theme/app_colors.dart';

class TeamSetupStep extends StatefulWidget {
  final List<Map<String, String>> teamMembers;
  final void Function(Map<String, String> member) onAdd;
  final void Function(String email) onRemove;

  const TeamSetupStep({
    super.key,
    required this.teamMembers,
    required this.onAdd,
    required this.onRemove,
  });

  @override
  State<TeamSetupStep> createState() => _TeamSetupStepState();
}

class _TeamSetupStepState extends State<TeamSetupStep> {
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final Set<String> _selectedRoleIds = {};
  late Future<ApiResponse<List<RoleModel>>> _roles;

  @override
  void initState() {
    super.initState();
    _roles = RolesRepository().getAllRoles();
  }

  void _reloadRoles() {
    setState(() {
      _selectedRoleIds.clear();
      _roles = RolesRepository().getAllRoles();
    });
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _addMember() {
    final firstName = _firstNameController.text.trim();
    final lastName = _lastNameController.text.trim();
    final phone = _phoneController.text.trim();
    final email = _emailController.text.trim().toLowerCase();
    final password = _passwordController.text;

    final validEmail = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);

    final validPhone = RegExp(r'^\+?[0-9]{7,15}$').hasMatch(phone);

    if (firstName.isEmpty ||
        lastName.isEmpty ||
        !validPhone ||
        !validEmail ||
        password.length < 8 ||
        _selectedRoleIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter valid member details and a password '
            'with at least 8 characters, and select workspace roles.',
          ),
        ),
      );

      return;
    }

    final alreadyExists = widget.teamMembers.any(
      (member) => member['email']?.toLowerCase() == email,
    );

    if (alreadyExists) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This member is already in the list.')),
      );

      return;
    }

    widget.onAdd({
      'firstName': firstName,
      'lastName': lastName,
      'phoneNumber': phone,
      'email': email,
      'password': password,
      'roleIds': jsonEncode(_selectedRoleIds.toList()..sort()),
    });

    _firstNameController.clear();
    _lastNameController.clear();
    _phoneController.clear();
    _emailController.clear();
    _passwordController.clear();
    setState(_selectedRoleIds.clear);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Add team members',
            style: TextStyle(
              color: theme.colorScheme.onSurface,
              fontSize: 21,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Accounts in this list are created when you continue. Unsubmitted forms are not saved to the server.',
            style: TextStyle(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: _buildTextField(
                  _firstNameController,
                  'First Name *',
                  Icons.person,
                  theme,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildTextField(
                  _lastNameController,
                  'Last Name *',
                  Icons.person_outline,
                  theme,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _buildTextField(
            _phoneController,
            'Phone Number *',
            Icons.phone,
            theme,
          ),
          const SizedBox(height: 8),
          _buildTextField(
            _emailController,
            'Email Address *',
            Icons.email,
            theme,
          ),
          const SizedBox(height: 8),
          _buildTextField(
            _passwordController,
            'Password *',
            Icons.lock,
            theme,
            isPassword: true,
          ),
          const SizedBox(height: 8),

          FutureBuilder<ApiResponse<List<RoleModel>>>(
            future: _roles,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              final result = snapshot.data;
              final roles = result?.data;
              if (result?.success != true || roles == null) {
                return TextButton(
                  onPressed: _reloadRoles,
                  child: const Text('Unable to load roles. Retry'),
                );
              }
              if (roles.isEmpty) {
                return const Text('No workspace roles available.');
              }
              return Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final role in roles)
                    FilterChip(
                      label: Text(role.name),
                      selected: _selectedRoleIds.contains(role.id),
                      onSelected: (selected) => setState(() {
                        if (selected) {
                          _selectedRoleIds.add(role.id);
                        } else {
                          _selectedRoleIds.remove(role.id);
                        }
                      }),
                    ),
                ],
              );
            },
          ),

          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _selectedRoleIds.isEmpty ? null : _addMember,
              icon: const Icon(Icons.add),
              label: const Text('Add Member to List'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),

          if (widget.teamMembers.isNotEmpty)
            ...widget.teamMembers.map((member) {
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: AppColors.primary.withValues(alpha: 0.2),
                  child: Text(
                    member['firstName']![0],
                    style: const TextStyle(color: AppColors.primary),
                  ),
                ),
                title: Text(
                  '${member['firstName']} ${member['lastName']}',
                  style: TextStyle(color: theme.colorScheme.onSurface),
                ),
                subtitle: Text(
                  member['email']!,
                  style: TextStyle(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.close, color: Colors.red),
                  onPressed: () => widget.onRemove(member['email']!),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildTextField(
    TextEditingController controller,
    String hint,
    IconData icon,
    ThemeData theme, {
    bool isPassword = false,
  }) {
    return TextField(
      controller: controller,
      obscureText: isPassword,
      style: TextStyle(color: theme.colorScheme.onSurface),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
        ),
        prefixIcon: Icon(
          icon,
          color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
          size: 20,
        ),
        filled: true,
        fillColor: theme.colorScheme.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: theme.dividerColor),
        ),
      ),
    );
  }
}
