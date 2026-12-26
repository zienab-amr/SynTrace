import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/shared/presentation/internal_reference_display.dart';

void main() {
  const id = '12345678-1234-4321-ABCD-1234567890AB';
  test(
    'presentation masks a UUID without changing issue keys or commit hashes',
    () {
      const original = 'Choose $id or TELOSAPP-23 (d17aa701)';
      expect(
        InternalReferenceDisplay.text(original),
        'Choose internal reference or TELOSAPP-23 (d17aa701)',
      );
      expect(InternalReferenceDisplay.choice(id, 0), 'Unnamed option 1');
      expect(InternalReferenceDisplay.choice('TELOSAPP', 1), 'TELOSAPP');
      expect(original, contains(id));
    },
  );
  test('authorized project names replace opaque choices', () {
    final labels = {id.toLowerCase(): 'Telos Mobile'};
    expect(
      InternalReferenceDisplay.choice(id, 0, labels: labels),
      'Telos Mobile',
    );
    expect(
      InternalReferenceDisplay.text('Choose $id', labels: labels),
      'Choose Telos Mobile',
    );
  });
  test('a streaming token does not expose a truncated GUID', () {
    expect(
      InternalReferenceDisplay.text('Choose 12345678-1234-43', streaming: true),
      'Choose internal reference',
    );
  });
}
