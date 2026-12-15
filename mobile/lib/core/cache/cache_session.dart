import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';

class CacheSession {
  CacheSession._();

  static final instance = CacheSession._();

  final Map<CancelToken, int> _requests = {};
  CancelToken trackRequest(CancelToken? existing) {
    final token = existing ?? CancelToken();
    _requests.update(token, (count) => count + 1, ifAbsent: () => 1);
    return token;
  }

  void releaseRequest(CancelToken? token) {
    final count = _requests[token];
    if (count == null) return;
    if (count <= 1) {
      _requests.remove(token);
    } else {
      _requests[token!] = count - 1;
    }
  }

  void _cancelRequests() {
    final tokens = _requests.keys.toList();
    _requests.clear();
    for (final token in tokens) {
      if (!token.isCancelled) token.cancel('Session changed');
    }
  }

  int _generation = 0;
  bool _blocked = true;

  int get generation => _generation;

  bool get isBlocked => _blocked;

  void activate() {
    _generation++;
    _blocked = false;
    _cancelRequests();
  }

  void invalidate() {
    _generation++;
    _blocked = true;
    _cancelRequests();
  }

  bool isValid({required CacheScope scope, required int generation}) {
    return !_blocked && generation == _generation && scope.isCurrentSession;
  }
}
