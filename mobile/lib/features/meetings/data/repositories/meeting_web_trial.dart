import '../models/meeting_publication_models.dart';

/// Extra restriction for an isolated web build. The backend still authorizes
/// every operation. A request ID identifies one operator and approved revision.
class MeetingWebTrial {
  MeetingWebTrial(this.requestId);

  final String requestId;
  MeetingPublicationStatus? _staged;
  bool _attempted = false;

  bool permits(MeetingPublicationPreparation plan, String operatorRequestId) =>
      !_attempted &&
      requestId.isNotEmpty &&
      requestId == operatorRequestId &&
      requestId == plan.request.requestId &&
      plan.projectKey == 'SYNTECH' &&
      plan.ready &&
      plan.publicationEnabled &&
      plan.subtasks.isEmpty &&
      plan.parentTypes.any((t) => t.id == plan.parentId && t.name == 'Task');

  void remember(
    MeetingPublicationPreparation plan,
    String operatorRequestId,
    MeetingPublicationStatus status,
  ) {
    if (!permits(plan, operatorRequestId) ||
        status.meetingId != plan.meetingId ||
        status.draftId != plan.draftId ||
        !status.matches(plan.stageRequest()) ||
        status.steps.length != 1) {
      throw StateError('Unexpected web trial plan.');
    }
    _staged = status;
  }

  bool canSend(MeetingPublicationStatus status, String operatorRequestId) =>
      !_attempted &&
      requestId == operatorRequestId &&
      _staged?.samePlan(status) == true &&
      status.steps.length == 1 &&
      status.canExecute(0);

  void consume() {
    // A lost response must lead to a status read, never a second transmission.
    _attempted = true;
    _staged = null;
  }
}
