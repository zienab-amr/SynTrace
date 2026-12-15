import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/audit/data/audit_entry.dart';

void main() {
  test(
    'Exact operation labels preserve unknown values and historical status',
    () {
      AuditEntry row(String operation) => AuditEntry(
        id: 1,
        operation: operation,
        statusCode: 409,
        occurredAtUtc: DateTime.utc(2026),
      );
      final end = row('POST api/meetings/live/{sessionId}/end');
      expect(end.title, 'End live meeting');
      expect(end.statusCode, 409);
      expect(end.operation, 'POST api/meetings/live/{sessionId}/end');
      expect(row('Other.operation').title, 'Other.operation');
    },
  );
}
