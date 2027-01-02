import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/network/api_response.dart';
import 'package:syntrace/features/auth/data/auth_repository.dart';
import 'package:syntrace/features/auth/data/models/auth_models.dart';
import 'package:syntrace/features/auth/data/pending_signup_service.dart';
import 'package:syntrace/features/auth/presentation/cubit/forgot_password_cubit.dart';
import 'package:syntrace/features/auth/presentation/cubit/login_cubit.dart';
import 'package:syntrace/features/auth/presentation/cubit/login_state.dart';
import 'package:syntrace/features/auth/presentation/cubit/signup_cubit.dart';
import 'package:syntrace/features/auth/presentation/cubit/signup_state.dart';

class _Auth extends AuthRepository {
  final deliveries = <Completer<ApiResponse<bool>>>[];
  final purposes = <OtpPurpose>[];
  final registrations = <SignupRequest>[];
  final logins = <LoginRequest>[];
  final resets = <ResetPasswordRequest>[];
  final registered = Completer<ApiResponse<RegisterResponse>>();
  final registering = Completer<void>();
  var verifications = 0;

  @override
  Future<ApiResponse<bool>> sendOtp(
    String email, {
    OtpPurpose purpose = OtpPurpose.registration,
  }) {
    purposes.add(purpose);
    final result = Completer<ApiResponse<bool>>();
    deliveries.add(result);
    return result.future;
  }

  @override
  Future<ApiResponse<OtpVerificationResult>> verifyOtp({
    required String email,
    required String otp,
  }) async {
    verifications++;
    return ApiResponse.success(
      data: OtpVerificationResult(
        verified: otp == '123456',
        verificationToken: otp == '123456' ? 'fixture' : null,
      ),
    );
  }

  @override
  Future<ApiResponse<RegisterResponse>> signup(SignupRequest request) {
    registrations.add(request);
    registering.complete();
    return registered.future;
  }

  @override
  Future<ApiResponse<AuthResponse>> login(LoginRequest request) async {
    logins.add(request);
    return ApiResponse.failure(message: 'Rejected');
  }

  @override
  Future<ApiResponse<bool>> resetPassword(ResetPasswordRequest request) async {
    resets.add(request);
    return ApiResponse.success(data: true);
  }
}

void main() {
  const email = 'qa@example.org';
  const sample = 'Test1!';
  final service = PendingSignupService.instance;
  late _Auth api;
  late SignupCubit signup;

  setUp(() {
    api = _Auth();
    signup = SignupCubit(repository: api);
  });
  tearDown(() async {
    service.clear();
    await signup.close();
  });

  Future<void> start(SignupCubit cubit) => cubit.sendOtp(
    companyName: ' QA ',
    firstName: 'Test',
    lastName: 'User',
    email: ' QA@example.org ',
    password: sample,
  );

  Future<void> sent() async {
    final pending = start(signup);
    api.deliveries.last.complete(ApiResponse.success(data: true));
    await pending;
    expect(signup.state, isA<OtpSent>());
  }

  void finish() {
    api.registered.complete(
      ApiResponse.success(
        data: const RegisterResponse(
          employeeId: 'employee',
          companyId: 'company',
          email: email,
        ),
      ),
    );
  }

  test('late send failure cannot clear a replacement signup', () async {
    final old = start(signup);
    signup.reset();
    await sent();
    final replacement = service.pendingRequest;
    api.deliveries.first.complete(ApiResponse.failure(message: 'Timed out'));
    await old;
    expect(service.pendingRequest, same(replacement));
    expect(signup.state, isA<OtpSent>());
  });

  test('leaving before delivery clears only the abandoned signup', () async {
    final form = SignupCubit(repository: api);
    final pending = start(form);
    await form.close();
    api.deliveries.single.complete(ApiResponse.success(data: true));
    await pending;
    expect(service.pendingRequest, isNull);
  });

  test('late account creation cannot clear a new signup', () async {
    await sent();
    final old = signup.verifyOtp(email: email, otp: '123456');
    await api.registering.future;
    signup.reset();
    await sent();
    final replacement = service.pendingRequest;
    finish();
    await old;
    expect(service.pendingRequest, same(replacement));
    expect(signup.state, isA<OtpSent>());
  });

  test('resend cooldown, failed verification, retry and cleanup', () async {
    await sent();
    await signup.resendOtp(email);
    expect(api.purposes, [OtpPurpose.registration]);
    await signup.verifyOtp(email: email, otp: '000000');
    expect(signup.state, isA<SignupError>());
    expect(api.registrations, isEmpty);
    finish();
    await signup.verifyOtp(email: email, otp: '123456');
    expect(api.registrations.single.email, email);
    expect(api.registrations.single.verificationToken, 'fixture');
    expect(signup.state, isA<SignupSuccess>());
    expect(service.pendingRequest, isNull);
  });

  test('expired signup code never reaches verification', () async {
    await sent();
    service.expiresAt = DateTime(2000);
    await signup.verifyOtp(email: email, otp: '123456');
    expect(signup.state, isA<SignupError>());
    expect(api.verifications, 0);
  });

  test('login blocks duplicate taps and recovers from rejection', () async {
    final login = LoginCubit(repository: api);
    addTearDown(login.close);
    await Future.wait([
      login.login(email: ' QA@example.org ', password: sample),
      login.login(email: email, password: sample),
    ]);
    expect(api.logins.single.email, email);
    expect(login.state, isA<LoginError>());
    await login.login(email: email, password: sample);
    expect(api.logins, hasLength(2));
  });

  test('reset validates confirmation and submits only once', () async {
    final reset = ForgotPasswordCubit(repository: api);
    addTearDown(reset.close);
    final sending = reset.sendCode(email);
    api.deliveries.single.complete(ApiResponse.success(data: true));
    await sending;
    await reset.sendCode(email);
    expect(api.purposes, [OtpPurpose.passwordReset]);
    await reset.reset(otp: '123456', password: sample, confirmation: '');
    expect(api.resets, isEmpty);
    for (var i = 0; i < 2; i++) {
      await reset.reset(otp: '123456', password: sample, confirmation: sample);
    }
    expect(api.resets.single.email, email);
    expect(reset.state.completed, isTrue);
  });
}
