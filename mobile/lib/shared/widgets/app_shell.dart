import 'package:flutter/material.dart';
import 'layouts/web_parity_shell.dart';

class AppShell extends StatelessWidget {
  final Widget child;
  const AppShell({super.key, required this.child});

  @override
  Widget build(BuildContext context) => WebParityShell(child: child);
}
