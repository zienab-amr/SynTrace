import 'package:equatable/equatable.dart';

class JiraEventModel extends Equatable {
  const JiraEventModel._(
    this.id,
    this.source,
    this.type,
    this.projectId,
    this.projectName,
    this.label,
    this.timestamp,
  );
  final String id, source, type, projectId, projectName, label;
  final DateTime timestamp;

  factory JiraEventModel.fromJson(Map row) {
    String field(String key) {
      final value = row[key];
      if (value is! String || value.trim().isEmpty) {
        throw const FormatException('Missing activity field');
      }
      return value;
    }

    final source = field('source');
    final type = field('type');
    if (!const {
      ('jira', 'issue'),
      ('github', 'commit'),
      ('github', 'pull_request'),
    }.contains((source, type))) {
      throw const FormatException('Unknown activity type');
    }
    return JiraEventModel._(
      field('id'),
      source,
      type,
      field('projectId'),
      field('projectName'),
      field('label'),
      DateTime.parse(field('atUtc')).toUtc(),
    );
  }
  @override
  List<Object?> get props => [
    id,
    source,
    type,
    projectId,
    projectName,
    label,
    timestamp,
  ];
}

class ActivityPage {
  const ActivityPage(this.items, this.nextOffset, this.limited);
  final List<JiraEventModel> items;
  final int? nextOffset;
  final bool limited;
  factory ActivityPage.fromJson(Map page, int offset) {
    final raw = page['items'];
    final next = page['nextOffset'];
    if (raw is! List ||
        raw.length > 30 ||
        page['limited'] is! bool ||
        (next != null &&
            (next is! int ||
                next != offset + 30 ||
                next > 570 ||
                raw.length != 30 ||
                page['limited'] == true))) {
      throw const FormatException('Invalid activity page');
    }
    return ActivityPage(
      raw.map((row) => JiraEventModel.fromJson(row as Map)).toList(),
      next as int?,
      page['limited'] as bool,
    );
  }
}
