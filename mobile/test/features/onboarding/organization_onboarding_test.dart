import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/onboarding/data/onboarding_service.dart';

Map<String, dynamic> response() => {
  'companyId': 'tenant-1',
  'organizationName': 'SynTrace',
  'status': 'inProgress',
  'isFinished': false,
  'currentStep': 2,
  'totalSteps': 5,
  'revision': 'initial',
  'industry': null,
  'teamSize': '11-50',
  'steps': {
    'organizationRegistered': true,
    'teamCreated': false,
    'projectCreated': false,
    'jiraConnected': true,
    'githubConnected': false,
  },
};

void main() {
  test('parses server draft and preserves false readiness', () {
    final value = OrganizationOnboarding.fromJson(response());
    expect(value.currentStep, 2);
    expect(value.industry, isNull);
    expect(value.steps['projectCreated'], false);
    expect(value.steps['jiraConnected'], true);
  });
  test('rejects incomplete readiness rather than inventing a false value', () {
    final body = response();
    (body['steps'] as Map).remove('jiraConnected');
    expect(() => OrganizationOnboarding.fromJson(body), throwsFormatException);
  });
  test('rejects inconsistent terminal status and invalid step', () {
    expect(
      () => OrganizationOnboarding.fromJson({
        ...response(),
        'status': 'completed',
      }),
      throwsFormatException,
    );
    expect(
      () => OrganizationOnboarding.fromJson({...response(), 'currentStep': 5}),
      throwsFormatException,
    );
  });
}
