import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/network/api_response.dart';
import 'package:syntrace/features/employees/data/models/employee_role_set.dart';
import 'package:syntrace/features/employees/presentation/widgets/employee_roles_dialog.dart';

EmployeeRoleSet snapshot(String revision, List<String> ids) =>
    EmployeeRoleSet.fromJson({
      'employeeId': 'member-1',
      'revision': revision,
      'roles': [
        for (final id in ids) {'id': id, 'name': id},
      ],
    }, employeeId: 'member-1');

void main() {
  final r1 = List.filled(64, 'A').join();
  final r2 = List.filled(64, 'B').join();
  test('replacement contains all selected IDs and exact original revision', () {
    final original = snapshot(r1, ['Developer', 'QA']);
    expect(original.replacementBody({'Developer', 'Lead'}), {
      'roleIds': ['Developer', 'Lead'],
      'revision': r1,
    });
    expect(original.replacementBody({})['roleIds'], isEmpty);
    expect(original.differsFrom({'QA', 'Developer'}), isFalse);
  });
  test('wrong employee and invalid revision are rejected', () {
    expect(
      () => EmployeeRoleSet.fromJson({
        'employeeId': 'other',
        'roles': [],
        'revision': r1,
      }, employeeId: 'member-1'),
      throwsFormatException,
    );
    expect(() => snapshot('bad', ['Developer']), throwsFormatException);
    expect(
      () => snapshot(r1, ['Developer', 'Developer']),
      throwsFormatException,
    );
  });
  testWidgets(
    '409 refreshes roles, resets stale draft and requires explicit new selection',
    (tester) async {
      var loads = 0;
      var writes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmployeeRolesDialog(
              memberName: 'Test member',
              isAuthorized: () => true,
              loadAssigned: () async => ApiResponse.success(
                data: ++loads == 1
                    ? snapshot(r1, ['Developer'])
                    : snapshot(r2, ['QA']),
              ),
              loadAvailable: () async => {
                'Developer': 'Developer',
                'QA': 'QA',
                'Lead': 'Lead',
              },
              save: (base, ids) async {
                writes++;
                expect(base.revision, r1);
                expect(ids, {'Developer', 'Lead'});
                return ApiResponse.failure(
                  message: 'Conflict',
                  statusCode: 409,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Lead'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save roles'));
      await tester.pumpAndSettle();
      expect(writes, 1);
      expect(loads, 2);
      final qa = tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, 'QA'),
      );
      final lead = tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, 'Lead'),
      );
      expect(qa.value, isTrue);
      expect(lead.value, isFalse);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save roles'),
            )
            .onPressed,
        isNull,
      );
    },
  );
}
