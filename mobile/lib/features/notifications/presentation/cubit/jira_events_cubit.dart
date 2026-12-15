import 'package:dio/dio.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../data/activity_repository.dart';
import 'jira_events_state.dart';

class JiraEventsCubit extends Cubit<JiraEventsState> {
  JiraEventsCubit({ActivityRepository? repository})
    : _repository = repository ?? ActivityRepository(),
      super(JiraEventsInitial());
  final ActivityRepository _repository;
  CancelToken? _request;
  String? _source;
  String? get source => _source;

  Future<void> filter(String? value) {
    _source = value;
    return loadEvents();
  }

  Future<void> loadEvents({bool more = false}) async {
    if (isClosed) return;
    final previous = state;
    final prior = more && previous is JiraEventsLoaded ? previous : null;
    if (more && (prior?.nextOffset == null || prior!.loading)) return;
    _request?.cancel();
    final token = _request = CancelToken();
    if (prior == null) {
      emit(JiraEventsLoading());
    } else {
      emit(
        JiraEventsLoaded(
          prior.events,
          nextOffset: prior.nextOffset,
          loading: true,
        ),
      );
    }
    try {
      final page = await _repository.list(
        _source,
        prior?.nextOffset ?? 0,
        token,
      );
      if (isClosed || token.isCancelled) return;
      if (page == null) {
        emit(const JiraEventsUnavailable());
        return;
      }
      final events = {
        for (final item in [...?prior?.events, ...page.items]) item.id: item,
      };
      emit(
        JiraEventsLoaded(
          events.values.toList(),
          nextOffset: page.nextOffset,
          limited: page.limited,
        ),
      );
    } catch (_) {
      if (!isClosed && !token.isCancelled) {
        emit(
          const JiraEventsError(
            'Check your access and connection, then retry.',
          ),
        );
      }
    }
  }

  @override
  Future<void> close() {
    _request?.cancel();
    return super.close();
  }
}
