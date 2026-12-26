import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/dashboard/data/models/dashboard_models.dart';

void main() {
  test('unavailable metrics are distinct from authorized empty counts', () {
    const missing = DashboardCounts(clientsUnavailable: true);
    const empty = DashboardCounts(clients: 0, activeClients: 0, knowledge: 0);
    expect(missing.clients, isNull);
    expect(missing.hasError, isTrue);
    expect(empty.clients, 0);
    expect(empty.hasError, isFalse);
    expect(const DashboardData(counts: empty), isNot(const DashboardData()));
  });
  test('bounded knowledge snapshot is represented explicitly', () {
    const counts = DashboardCounts(knowledge: 200, knowledgeLimited: true);
    expect(counts.knowledgeLimited, isTrue);
    expect(counts.knowledge, 200);
  });
}
