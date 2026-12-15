enum LiveMeetingStatus {
  created,
  starting,
  active,
  ending,
  ended,
  cancelled,
  failed;

  static LiveMeetingStatus parse(Object? value) => values.firstWhere(
    (item) => item.name.toLowerCase() == value.toString().toLowerCase(),
    orElse: () => throw const FormatException('Invalid meeting status.'),
  );
}

enum MeetingProcessingStatus {
  notStarted,
  running,
  finalizing,
  completed,
  failed;

  static MeetingProcessingStatus parse(Object? value) => values.firstWhere(
    (item) => item.name.toLowerCase() == value.toString().toLowerCase(),
    orElse: () => throw const FormatException('Invalid processing status.'),
  );
}

String requiredMeetingString(Map json, String key) {
  final value = json[key];

  if (value is! String || value.trim().isEmpty) {
    throw FormatException('Invalid meeting field: $key');
  }

  return value;
}

bool requiredMeetingBool(Map json, String key) {
  final value = json[key];

  if (value is! bool) {
    throw FormatException('Invalid meeting field: $key');
  }

  return value;
}

DateTime? meetingDate(Object? value) {
  if (value == null) return null;

  if (value is! String) {
    throw const FormatException('Invalid meeting date.');
  }

  // SQL DateTime UTC fields can arrive without an explicit offset.
  final hasZone = RegExp(
    r'(Z|[+-]\d{2}:?\d{2})$',
    caseSensitive: false,
  ).hasMatch(value);
  return DateTime.parse(hasZone ? value : '${value}Z').toUtc();
}

class LiveMeetingRoom {
  const LiveMeetingRoom({
    required this.id,
    required this.projectId,
    required this.title,
    required this.hostEmployeeId,
    required this.isHost,
    required this.status,
    required this.processingStatus,
    required this.createdAtUtc,
    this.startedAtUtc,
    this.endedAtUtc,
  });

  final String id;
  final String projectId;
  final String title;
  final String hostEmployeeId;
  final bool isHost;
  final LiveMeetingStatus status;
  final MeetingProcessingStatus processingStatus;
  final DateTime createdAtUtc;
  final DateTime? startedAtUtc;
  final DateTime? endedAtUtc;

  bool get isActive => status == LiveMeetingStatus.active;

  bool get isTerminal =>
      status == LiveMeetingStatus.ended ||
      status == LiveMeetingStatus.cancelled ||
      status == LiveMeetingStatus.failed;

  bool get canStart => isHost && status == LiveMeetingStatus.created;

  bool get canCancel => isHost && status == LiveMeetingStatus.created;

  factory LiveMeetingRoom.fromJson(Map json) {
    return LiveMeetingRoom(
      id: requiredMeetingString(json, 'id'),
      projectId: requiredMeetingString(json, 'projectId'),
      title: requiredMeetingString(json, 'title'),
      hostEmployeeId: requiredMeetingString(json, 'hostEmployeeId'),
      isHost: requiredMeetingBool(json, 'isHost'),
      status: LiveMeetingStatus.parse(json['status']),
      processingStatus: MeetingProcessingStatus.parse(json['processingStatus']),
      createdAtUtc:
          meetingDate(json['createdAtUtc']) ??
          (throw const FormatException('Missing creation date.')),
      startedAtUtc: meetingDate(json['startedAtUtc']),
      endedAtUtc: meetingDate(json['endedAtUtc']),
    );
  }
}
