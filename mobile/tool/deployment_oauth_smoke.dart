import 'dart:io';

import '../test/core/config/deployment_oauth_cases.dart';

void main() {
  var passed = 0;
  for (final (description, run) in deploymentOAuthCases()) {
    try {
      run();
      passed++;
    } catch (_) {
      throw StateError('FAIL: $description');
    }
  }
  stdout.writeln('PASS: $passed deployment and OAuth contract cases.');
}
