import 'package:syntrace/core/state/base_state.dart';

import '../../data/models/jira_event_model.dart';

abstract class JiraEventsState extends BaseState {
  const JiraEventsState();
}

class JiraEventsInitial extends JiraEventsState {}

class JiraEventsLoading extends JiraEventsState {}

class JiraEventsLoaded extends JiraEventsState {
  final List<JiraEventModel> events;

  final int? nextOffset;
  final bool limited, loading;
  const JiraEventsLoaded(
    this.events, {
    this.nextOffset,
    this.limited = false,
    this.loading = false,
  });

  @override
  List<Object?> get props => [events, nextOffset, limited, loading];
}

class JiraEventsUnavailable extends JiraEventsState {
  const JiraEventsUnavailable();
}

class JiraEventsError extends JiraEventsState {
  final String message;

  const JiraEventsError(this.message);

  @override
  List<Object?> get props => [message];
}
