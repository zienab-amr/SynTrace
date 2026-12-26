import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/permissions/assistant_permission_policy.dart';

void main() {
  test('assistant use also needs projects read', () {
    expect(
      AssistantPermissionPolicy.canAsk({'Assistant.Use'}.contains),
      isFalse,
    );
    expect(
      AssistantPermissionPolicy.canAsk(
        {'Assistant.Use', 'Projects.Read'}.contains,
      ),
      isTrue,
    );
  });
  test('existing conversation needs history grant', () {
    final grants = {'Assistant.Use', 'Projects.Read'};
    expect(
      AssistantPermissionPolicy.canAsk(grants.contains, existing: true),
      isFalse,
    );
    grants.add('Assistant.ReadHistory');
    expect(
      AssistantPermissionPolicy.canAsk(grants.contains, existing: true),
      isTrue,
    );
  });
  test('deleting through visible history needs read and delete', () {
    expect(
      AssistantPermissionPolicy.canDeleteHistory(
        {'Assistant.DeleteHistory'}.contains,
      ),
      isFalse,
    );
    expect(
      AssistantPermissionPolicy.canDeleteHistory(
        {'Assistant.DeleteHistory', 'Assistant.ReadHistory'}.contains,
      ),
      isTrue,
    );
  });
  test('redacted content recognized exactly', () {
    expect(
      AssistantPermissionPolicy.isRedacted(
        AssistantPermissionPolicy.redactedContent,
      ),
      isTrue,
    );
    expect(AssistantPermissionPolicy.isRedacted('Normal answer'), isFalse);
  });
}
