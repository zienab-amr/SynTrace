import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/dashboard/presentation/widgets/web_dashboard_overview.dart';
import 'package:syntrace/features/projects/data/models/project_api_model.dart';

void main() {
  test('unavailable project data is not an empty portfolio', () {
    expect(OverviewHealth.count(null), isNull);
  });
  test('empty portfolio has zero reported counts', () {
    expect(OverviewHealth.count([])!.values.every((v) => v == 0), isTrue);
  });
  test('null and unknown status remain unreported rather than not started', () {
    final counts = OverviewHealth.count(const [
      ProjectApiModel(
        id: '1',
        name: 'One',
        clientId: 'c',
        status: ProjectApiStatus.inProgress,
      ),
      ProjectApiModel(id: '2', name: 'Two', clientId: 'c'),
      ProjectApiModel(
        id: '3',
        name: 'Three',
        clientId: 'c',
        status: ProjectApiStatus.unknown,
      ),
      ProjectApiModel(
        id: '4',
        name: 'Four',
        clientId: 'c',
        status: ProjectApiStatus.completed,
      ),
    ])!;
    expect(counts[ProjectApiStatus.unknown], 2);
    expect(counts[ProjectApiStatus.notStarted], 0);
    expect(counts[ProjectApiStatus.inProgress], 1);
    expect(counts[ProjectApiStatus.completed], 1);
  });
}
