import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/presentation/utils/chat_composer_policy.dart';

void main() {
  test('paste replaces selection and preserves surrounding text', () {
    final value = ChatComposerPolicy.insert(
      const TextEditingValue(
        text: 'abc def',
        selection: TextSelection(baseOffset: 0, extentOffset: 3),
      ),
      'new',
    );
    expect(value.text, 'new def');
    expect(value.selection.baseOffset, 3);
  });
  test('paste appends if cursor is invalid', () {
    expect(
      ChatComposerPolicy.insert(const TextEditingValue(text: 'hi'), '!').text,
      'hi!',
    );
  });
  test('typewriter reveals grapheme clusters without changing text', () {
    const text = 'A👩‍💻ب';
    expect(ChatComposerPolicy.chunks(text).toList(), ['A', '👩‍💻', 'ب']);
    final long = List.filled(2000, 'a').join();
    expect(ChatComposerPolicy.chunks(long).length, lessThanOrEqualTo(480));
    expect(ChatComposerPolicy.chunks(long).join(), long);
  });
}
