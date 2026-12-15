import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/cache/cache_session.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';

import '../../data/repositories/live_meeting_repository.dart';

class MeetingAccessController {
  MeetingAccessController()
    : _scope = CacheScope.fromCurrentUser(),
      _generation = CacheSession.instance.generation;

  final CacheScope? _scope;
  final int _generation;

  bool get sameSession {
    final scope = _scope;

    return scope != null &&
        CacheSession.instance.isValid(scope: scope, generation: _generation);
  }

  bool get canReadMeetings {
    if (!sameSession) return false;

    final access = PermissionRuntime.instance.cubit.state;

    return access.snapshot != null &&
        access.allows('Projects.Read') &&
        (access.allows('Meetings.ReadPending') ||
            access.allows('Meetings.ReadApproved') ||
            access.allows('Meetings.ManageLiveSessions'));
  }

  Future<LiveMeetingRepository?> recover() async {
    if (!sameSession) return null;

    final ready = await PermissionRuntime.instance.ensureReady();

    if (!ready || !sameSession || !canReadMeetings) {
      return null;
    }

    return LiveMeetingRepository();
  }
}
