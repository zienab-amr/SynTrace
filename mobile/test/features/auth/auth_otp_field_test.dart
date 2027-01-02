import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/auth/presentation/widgets/auth_otp_field.dart';

void main() {
  testWidgets('OTP renders six cells and validates exactly six digits', (
    tester,
  ) async {
    final controller = TextEditingController();
    final form = GlobalKey<FormState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Form(
            key: form,
            child: AuthOtpField(controller: controller),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      expect(find.byKey(ValueKey('otp-cell-$i')), findsOneWidget);
    }
    expect(form.currentState!.validate(), isFalse);
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('otp-input')),
      '12a345678',
    );
    await tester.pump();
    expect(controller.text, '123456');
    expect(form.currentState!.validate(), isTrue);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('OTP fits a compact form and clears when resending', (
    tester,
  ) async {
    final controller = TextEditingController(text: '123456');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 250,
              child: AuthOtpField(controller: controller),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('6'), findsOneWidget);
    controller.clear();
    await tester.pump();
    expect(find.text('6'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
