import 'package:flutter_test/flutter_test.dart';

import 'deployment_oauth_cases.dart';

void main() {
  for (final (description, run) in deploymentOAuthCases()) {
    test(description, run);
  }
}
