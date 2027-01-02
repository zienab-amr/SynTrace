import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_detail_boundary.dart';
import 'package:syntrace/core/permissions/permission_snapshot.dart';
import 'package:syntrace/core/permissions/permission_state.dart';
import 'package:syntrace/core/services/current_user_service.dart';

class _Permissions extends PermissionCubit {
  void verify() {
    final guard = CacheSessionGuard.capture(CacheScope.fromCurrentUser()!);
    emit(
      PermissionState.ready(
        PermissionSnapshot.fromJson({
          'companyId': 'test-company',
          'employeeId': 'test-employee',
          'roles': <Object>[],
          'isCompanyAdmin': false,
          'permissions': ['Meetings.ReadPending'],
          'revision': List.filled(64, 'a').join(),
        }),
        guard,
      ),
    );
  }

  void revoke() => emit(const PermissionState.loading());
}

void main() {
  testWidgets(
    'open detail never restores the old private object after revalidation',
    (tester) async {
      CacheSession.instance.activate();
      CurrentUserService.instance.userNotifier.value = const UserModel(
        id: 'test-employee',
        name: 'Member',
        email: 'member@example.test',
        role: UserRole.developer,
        tenantId: 'test-company',
      );
      final cubit = _Permissions()..verify();
      addTearDown(() async {
        await cubit.close();
        CacheSession.instance.invalidate();
        CurrentUserService.instance.userNotifier.value = null;
      });
      final original = cubit.state;
      await tester.pumpWidget(
        MaterialApp(
          home: PermissionDetailBoundary(
            access: original,
            permissions: cubit,
            child: const Text('Private meeting'),
          ),
        ),
      );
      expect(find.text('Private meeting'), findsOneWidget);
      cubit.revoke();
      await tester.pump();
      expect(find.text('Private meeting'), findsNothing);
      cubit.verify();
      await tester.pump();
      expect(find.text('Private meeting'), findsNothing);
      expect(
        find.text('Access changed. Close this view and reopen it.'),
        findsOneWidget,
      );
    },
  );
}
