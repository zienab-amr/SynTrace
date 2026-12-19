import 'package:equatable/equatable.dart';

/// Server-owned aggregate; a missing/restricted value is never a zero.
class DashboardMetric extends Equatable {
  final String state;
  final String? reason;
  final Map<String, int> counts;
  final Map<String, Map<String, int>> groups;

  const DashboardMetric(
    this.state, {
    this.reason,
    this.counts = const {},
    this.groups = const {},
  });

  factory DashboardMetric.fromJson(Object? raw) {
    if (raw is! Map) return const DashboardMetric('unavailable');
    final state = raw['state'];
    final reason = raw['reason'];
    final data = raw['data'];
    if (state != 'available' && state != 'partial') {
      return DashboardMetric(
        state == 'forbidden' ? 'forbidden' : 'unavailable',
        reason: reason is String ? reason : null,
      );
    }
    if (data is! Map) return const DashboardMetric('unavailable');
    return DashboardMetric(
      state as String,
      reason: reason is String ? reason : null,
      groups: Map.unmodifiable({
        for (final key in ['byStatus', 'byPriority'])
          if (data[key] is List)
            key: Map<String, int>.unmodifiable({
              for (final row in data[key] as List)
                if (row is Map &&
                    row['count'] is int &&
                    (row['count'] as int) >= 0)
                  (row['key'] is String &&
                              (row['key'] as String).trim().isNotEmpty
                          ? (row['key'] as String).trim()
                          : 'Unspecified'):
                      row['count'] as int,
            }),
      }),
      counts: Map.unmodifiable({
        for (final entry in data.entries)
          if (entry.key is String &&
              entry.value is int &&
              (entry.value as int) >= 0)
            entry.key as String: entry.value as int,
      }),
    );
  }

  int? count(String key) => counts[key];
  Map<String, int>? group(String key) => groups[key];
  String get label => switch (state) {
    'forbidden' => 'Restricted',
    'partial' => 'Partial snapshot',
    'available' => 'Available',
    _ => 'Unavailable',
  };
  @override
  List<Object?> get props => [state, reason, counts, groups];
}

class DashboardStatistics extends Equatable {
  final Map<String, DashboardMetric> metrics;
  const DashboardStatistics(this.metrics);
  static const keys = [
    'projects',
    'employees',
    'clients',
    'tasks',
    'myTasks',
    'sprints',
    'gitHub',
  ];

  factory DashboardStatistics.fromJson(Map raw) => DashboardStatistics(
    Map.unmodifiable({
      for (final key in keys)
        key: DashboardMetric.fromJson(
          raw[key] ?? (key == 'gitHub' ? raw['github'] : null),
        ),
    }),
  );

  factory DashboardStatistics.unavailable({bool restricted = false}) =>
      DashboardStatistics(
        Map.unmodifiable({
          for (final key in keys)
            key: DashboardMetric(restricted ? 'forbidden' : 'unavailable'),
        }),
      );

  DashboardMetric metric(String key) =>
      metrics[key] ?? const DashboardMetric('unavailable');
  @override
  List<Object?> get props => [metrics];
}
