import 'package:dio/dio.dart';
import 'package:syntrace/core/cache/cache_scope.dart';
import 'package:syntrace/core/models/user_model.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/core/network/api_endpoints.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/core/services/self_profile_session_guard.dart';

class SelfProfileDetails {
  final UserModel user;
  final String firstName;
  final String lastName;

  const SelfProfileDetails({
    required this.user,
    required this.firstName,
    required this.lastName,
  });

  factory SelfProfileDetails.fromResponse(Object? raw, UserModel current) {
    if (raw is! Map ||
        raw['id'] != current.id ||
        raw['companyId'] != current.tenantId) {
      throw const FormatException('Invalid profile identity.');
    }
    final first = raw['firstName'];
    final last = raw['lastName'];
    final email = raw['email'];
    final phone = raw['phoneNumber'];
    final company = raw['companyName'];
    if (first is! String ||
        first.trim().isEmpty ||
        last is! String ||
        last.trim().isEmpty ||
        (email != null && email is! String) ||
        (phone != null && phone is! String) ||
        (company != null && company is! String)) {
      throw const FormatException('Invalid profile response.');
    }
    // Only display data is updated. Never derive grants or change session roles
    // from this endpoint; the authorization snapshot remains independent.
    final updated = UserModel(
      id: current.id,
      name: '${first.trim()} ${last.trim()}',
      email: (email as String?) ?? current.email,
      role: current.role,
      roleNames: current.roleNames,
      tenantId: current.tenantId,
      companyName: company is String && company.trim().isNotEmpty
          ? company.trim()
          : current.companyName,
      avatarUrl: current.avatarUrl,
      phoneNumber: phone as String?,
      createdAt: current.createdAt,
      updatedAt: current.updatedAt,
    );
    return SelfProfileDetails(
      user: updated,
      firstName: first.trim(),
      lastName: last.trim(),
    );
  }
}

/// Authenticated self-profile operations, independent of feature permission epochs.
class SelfProfileService {
  final _session = CurrentUserService.instance;
  // Serialize reads and edits within an auth generation, so a delayed read
  // cannot overwrite a later successful edit. New sessions have their own queue.
  static final _queues = <int, Future<void>>{};

  SelfProfileSessionGuard _capture() {
    final scope = CacheScope.fromCurrentUser();
    if (scope == null) throw StateError('Sign in to continue.');
    return SelfProfileSessionGuard.capture(scope);
  }

  Options _options(SelfProfileSessionGuard guard) => Options(
    extra: {'auth_generation': guard.generation, 'allow_retry': false},
  );

  Future<SelfProfileDetails> _run(
    SelfProfileSessionGuard guard,
    Future<Response> Function() request,
  ) {
    final previous = _queues[guard.generation] ?? Future<void>.value();
    final operation = previous.then((_) async {
      guard.ensureValid();
      return _accept(await request(), guard);
    });
    final tail = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    _queues[guard.generation] = tail;
    return operation.whenComplete(() {
      if (identical(_queues[guard.generation], tail)) {
        _queues.remove(guard.generation);
      }
    });
  }

  Future<SelfProfileDetails> refresh() async {
    final guard = _capture();
    return _run(
      guard,
      () => ApiClient.instance.get(
        ApiEndpoints.myProfile,
        options: _options(guard),
      ),
    );
  }

  Future<SelfProfileDetails> update({
    required String firstName,
    required String lastName,
    required String phoneNumber,
  }) async {
    final first = firstName.trim();
    final last = lastName.trim();
    final phone = phoneNumber.trim();
    if (first.isEmpty ||
        last.isEmpty ||
        first.length > 100 ||
        last.length > 100 ||
        phone.length > 40) {
      throw ArgumentError('Check your profile details.');
    }
    final guard = _capture();
    return _run(
      guard,
      () => ApiClient.instance.put(
        ApiEndpoints.myProfile,
        data: {
          'firstName': first,
          'lastName': last,
          'phoneNumber': phone.isEmpty ? null : phone,
        },
        options: _options(guard),
      ),
    );
  }

  Future<SelfProfileDetails> _accept(
    Response response,
    SelfProfileSessionGuard guard,
  ) async {
    guard.ensureValid();
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      throw DioException(
        requestOptions: response.requestOptions,
        response: response,
        type: DioExceptionType.badResponse,
      );
    }
    final current = _session.user;
    if (current == null) throw StateError('Profile session changed.');
    final details = SelfProfileDetails.fromResponse(response.data, current);
    guard.ensureValid();
    await _session.setUser(details.user);
    guard.ensureValid();
    return details;
  }
}
