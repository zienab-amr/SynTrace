import 'live_meeting_room.dart';

/// Server-owned finalization state. A hidden source is not a missing transcript.
class MeetingFinalizationState {
  const MeetingFinalizationState({
    required this.meetingId,
    required this.meetingStatus,
    required this.processingStatus,
    required this.transcriptSequence,
    required this.captureIncomplete,
    required this.isBusy,
    this.analysisSourceId,
  });
  final String meetingId;
  final LiveMeetingStatus meetingStatus;
  final MeetingProcessingStatus processingStatus;
  final int transcriptSequence;
  final bool captureIncomplete;
  final bool isBusy;
  final String? analysisSourceId;

  bool get ready =>
      meetingStatus == LiveMeetingStatus.ended &&
      processingStatus == MeetingProcessingStatus.completed &&
      analysisSourceId != null;
  bool get completed =>
      meetingStatus == LiveMeetingStatus.ended &&
      processingStatus == MeetingProcessingStatus.completed;
  bool get failed =>
      processingStatus == MeetingProcessingStatus.failed ||
      meetingStatus == LiveMeetingStatus.failed ||
      meetingStatus == LiveMeetingStatus.cancelled;
  bool get noTranscript =>
      completed && transcriptSequence == 0 && analysisSourceId == null;
  bool get shouldPoll => !completed && !failed;

  String get title {
    if (failed) return 'Meeting analysis failed or is unavailable';
    if (ready) return 'Meeting analysis ready for review';
    if (noTranscript) return 'No transcript available for analysis';
    if (completed) return 'Analysis review unavailable for this account';
    return 'Preparing meeting analysis';
  }

  factory MeetingFinalizationState.fromJson(Map json, String expectedId) {
    final id = requiredMeetingString(json, 'meetingId');
    final sequence = json['transcriptSequence'];
    final source = json['analysisSourceId'];
    if (id != expectedId ||
        sequence is! int ||
        sequence < 0 ||
        (source != null && (source is! String || source.trim().isEmpty))) {
      throw const FormatException('Invalid meeting finalization state.');
    }
    return MeetingFinalizationState(
      meetingId: id,
      meetingStatus: LiveMeetingStatus.parse(json['meetingStatus']),
      processingStatus: MeetingProcessingStatus.parse(json['processingStatus']),
      transcriptSequence: sequence,
      captureIncomplete: requiredMeetingBool(json, 'captureIncomplete'),
      isBusy: requiredMeetingBool(json, 'isBusy'),
      analysisSourceId: source as String?,
    );
  }
}
