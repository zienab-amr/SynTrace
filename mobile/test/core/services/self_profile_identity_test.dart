import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_authorization_fence.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/services/self_profile_service.dart';
import 'package:syntrace/core/services/self_profile_session_guard.dart';

const user = UserModel(
  id: 'employee-a',
  name: 'emailprefix',
  email: 'test@example.test',
  role: UserRole.viewer,
  roleNames: ['Developer'],
  tenantId: 'company-a',
);
Map<String, dynamic> profile() => {
  'id': 'employee-a',
  'companyId': 'company-a',
  'firstName': ' First ',
  'lastName': ' Last ',
  'email': user.email,
  'phoneNumber': null,
  'roles': [
    {'id': 'role-a', 'name': 'Different role'},
  ],
};

void main() {
  test('reads actual registered name, without granting profile roles', () {
    final result = SelfProfileDetails.fromResponse(profile(), user).user;
    expect(result.name, 'First Last');
    expect(result.role, user.role);
    expect(result.roleNames, user.roleNames);
    expect(result.companyName, isNull);
  });
  test(
    'reads server company name and retains verified previous name if absent',
    () {
      final result = SelfProfileDetails.fromResponse({
        ...profile(),
        'companyName': ' Real company ',
      }, user).user;
      expect(result.companyName, 'Real company');
      expect(
        SelfProfileDetails.fromResponse(profile(), result).user.companyName,
        'Real company',
      );
    },
  );
  test('rejects cross-account and cross-company profile', () {
    expect(
      () => SelfProfileDetails.fromResponse({
        ...profile(),
        'id': 'employee-b',
      }, user),
      throwsFormatException,
    );
    expect(
      () => SelfProfileDetails.fromResponse({
        ...profile(),
        'companyId': 'company-b',
      }, user),
      throwsFormatException,
    );
  });
  test(
    'profile survives permission epoch rotation but not a new auth session',
    () {
      final session = CacheSession.instance;
      final current = CurrentUserService.instance;
      session.activate();
      current.userNotifier.value = user;
      addTearDown(() {
        session.invalidate();
        current.userNotifier.value = null;
        CacheAuthorizationFence.instance.reset();
      });
      final guard = SelfProfileSessionGuard.capture(
        CacheScope.fromCurrentUser()!,
      );
      CacheAuthorizationFence.instance.suspend(revoke: true);
      expect(guard.isValid, isTrue);
      session.invalidate();
      expect(guard.isValid, isFalse);
      session.activate();
      expect(guard.isValid, isFalse);
    },
  );
}
