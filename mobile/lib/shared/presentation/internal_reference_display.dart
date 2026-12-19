/// Presentation-only masking. Request payloads and model IDs remain unchanged.
class InternalReferenceDisplay {
  InternalReferenceDisplay._();
  static final _uuid = RegExp(
    r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
    caseSensitive: false,
  );
  // Streaming chunks may finish halfway through a GUID.
  static final _uuidPrefix = RegExp(
    r'\b[0-9a-f]{8}-(?:[0-9a-f]{0,4}(?:-[0-9a-f]{0,4}(?:-[0-9a-f]{0,4}(?:-[0-9a-f]{0,12})?)?)?)$',
    caseSensitive: false,
  );
  static bool isIdentifier(String value) =>
      value.trim().length == 36 &&
      _uuid.stringMatch(value.trim()) == value.trim();

  static String text(
    String value, {
    bool streaming = false,
    Map<String, String> labels = const {},
  }) {
    final masked = value.replaceAllMapped(_uuid, (match) {
      return labels[match.group(0)!.toLowerCase()] ?? 'internal reference';
    });
    return streaming
        ? masked.replaceAll(_uuidPrefix, 'internal reference')
        : masked;
  }

  static String choice(
    String value,
    int position, {
    Map<String, String> labels = const {},
  }) => isIdentifier(value)
      ? labels[value.trim().toLowerCase()] ?? 'Unnamed option ${position + 1}'
      : text(value, labels: labels);
}
