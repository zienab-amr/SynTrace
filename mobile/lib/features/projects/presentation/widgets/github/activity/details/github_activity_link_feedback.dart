import 'package:material_ui/material_ui.dart';

void showGitHubActivityLinkError(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('Unable to open the source link.')),
  );
}
