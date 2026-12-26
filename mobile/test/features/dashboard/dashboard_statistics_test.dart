import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/dashboard/data/models/dashboard_statistics.dart';

void main() {
  test('authorized zero is not a restricted or unavailable value', () {
    final result = DashboardStatistics.fromJson({
      'projects': {
        'state': 'available',
        'data': {'total': 0},
      },
      'employees': {
        'state': 'forbidden',
        'data': {'total': 99},
      },
      'clients': {'state': 'unavailable', 'data': null},
    });
    expect(result.metric('projects').count('total'), 0);
    expect(result.metric('employees').count('total'), isNull);
    expect(result.metric('employees').label, 'Restricted');
    expect(result.metric('clients').count('total'), isNull);
  });
  test('partial snapshots preserve counts and missing values', () {
    final metric = DashboardMetric.fromJson({
      'state': 'partial',
      'reason': 'jiraSyncNotCompleted',
      'data': {'total': 10, 'bugs': 0, 'overdue': null, 'unknown': -1},
    });
    expect(metric.label, 'Partial snapshot');
    expect(metric.count('total'), 10);
    expect(metric.count('bugs'), 0);
    expect(metric.count('overdue'), isNull);
    expect(metric.count('unknown'), isNull);
  });
  test('github key is resolved and malformed metrics fail closed', () {
    final result = DashboardStatistics.fromJson({
      'gitHub': {
        'state': 'available',
        'data': {'repositories': 2},
      },
      'tasks': {'state': 'available', 'data': null},
    });
    expect(result.metric('gitHub').count('repositories'), 2);
    expect(result.metric('tasks').label, 'Unavailable');
    expect(result.metric('myTasks').count('total'), isNull);
  });
  test('grouped values are typed and restricted metrics discard groups', () {
    final value = DashboardMetric.fromJson({
      'state': 'available',
      'data': {
        'byStatus': [
          {'key': 'To Do', 'count': 26},
          {'key': 'Invalid', 'count': -1},
          {'key': 'Invalid type', 'count': '2'},
        ],
      },
    });
    expect(value.group('byStatus'), {'To Do': 26});
    final restricted = DashboardMetric.fromJson({
      'state': 'forbidden',
      'data': {
        'byStatus': [
          {'key': 'Secret', 'count': 99},
        ],
      },
    });
    expect(restricted.group('byStatus'), isNull);
  });
}
