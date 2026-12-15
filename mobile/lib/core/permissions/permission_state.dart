import 'package:syntrace/core/cache/cache_session_guard.dart';
import 'permission_snapshot.dart';

enum PermissionStatus { signedOut, loading, ready, unavailable }

class PermissionState {
  final PermissionStatus status;
  final PermissionSnapshot? _snapshot;
  final CacheSessionGuard? _guard;

  const PermissionState.signedOut()
    : status = PermissionStatus.signedOut,
      _snapshot = null,
      _guard = null;
  const PermissionState.loading()
    : status = PermissionStatus.loading,
      _snapshot = null,
      _guard = null;
  const PermissionState.unavailable()
    : status = PermissionStatus.unavailable,
      _snapshot = null,
      _guard = null;
  const PermissionState.ready(
    PermissionSnapshot snapshot,
    CacheSessionGuard guard,
  ) : status = PermissionStatus.ready,
      _snapshot = snapshot,
      _guard = guard;

  PermissionSnapshot? get snapshot =>
      status == PermissionStatus.ready && _guard?.isValid == true
      ? _snapshot
      : null;

  bool allows(String key) => snapshot?.allows(key) ?? false;
  bool get isCompanyManager => snapshot?.isCompanyManager ?? false;
  bool get isCompanyAdmin => isCompanyManager;
}
