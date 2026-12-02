import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/router/routes.dart';
import '../cubit/forgot_password_cubit.dart';
import '../cubit/forgot_password_state.dart';
import '../validators/auth_validators.dart';
import '../widgets/auth_button.dart';
import '../widgets/auth_footer.dart';
import '../widgets/auth_screen_layout.dart';
import '../widgets/auth_text_field.dart';

class ForgotPasswordScreen extends StatefulWidget {
  final String initialEmail;
  const ForgotPasswordScreen({super.key, this.initialEmail = ''});
  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

enum _ResetStep { email, code, password }

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _emailForm = GlobalKey<FormState>();
  final _codeForm = GlobalKey<FormState>();
  final _passwordForm = GlobalKey<FormState>();
  late final TextEditingController _email;
  final _otp = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  Timer? _timer;
  bool _enterPassword = false;

  @override
  void initState() {
    super.initState();
    _email = TextEditingController(text: widget.initialEmail);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    _otp.dispose();
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  _ResetStep _step(ForgotPasswordState state) {
    if (state.email == null) return _ResetStep.email;
    return _enterPassword ? _ResetStep.password : _ResetStep.code;
  }

  void _submit(ForgotPasswordState state) {
    if (state.busy || state.completed) return;
    final cubit = context.read<ForgotPasswordCubit>();
    switch (_step(state)) {
      case _ResetStep.email:
        if (!(_emailForm.currentState?.validate() ?? false)) return;
        FocusScope.of(context).unfocus();
        cubit.sendCode(_email.text);
        break;
      case _ResetStep.code:
        if (!(_codeForm.currentState?.validate() ?? false)) return;
        FocusScope.of(context).unfocus();
        // Only validate the code format here. The server validates and
        // consumes the reset OTP atomically during resetPassword.
        setState(() => _enterPassword = true);
        break;
      case _ResetStep.password:
        if (!(_passwordForm.currentState?.validate() ?? false)) return;
        FocusScope.of(context).unfocus();
        cubit.reset(
          otp: _otp.text,
          password: _password.text,
          confirmation: _confirmation.text,
        );
        break;
    }
  }

  void _backToCode() {
    FocusScope.of(context).unfocus();
    _password.clear();
    _confirmation.clear();
    setState(() => _enterPassword = false);
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ForgotPasswordCubit, ForgotPasswordState>(
      listener: (context, state) {
        if (state.message != null) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(state.message!)));
        }
        if (state.completed) {
          _otp.clear();
          _password.clear();
          _confirmation.clear();
          context.go(AppRoutes.login);
        }
      },
      builder: (context, state) {
        final step = _step(state);
        final remaining =
            state.resendAt?.difference(DateTime.now()).inMilliseconds ?? 0;
        final seconds = remaining > 0 ? (remaining / 1000).ceil() : 0;
        final (title, subtitle, label) = switch (step) {
          _ResetStep.email => (
            'Forgot password?',
            'Enter your registered work email to request a reset code.',
            seconds > 0 ? 'Try again in ${seconds}s' : 'Send reset code',
          ),
          _ResetStep.code => (
            'Enter verification code',
            'If an account exists, a code was requested for ${state.email}. Check your inbox and spam folder.',
            'Continue',
          ),
          _ResetStep.password => (
            'Create new password',
            'Choose a new password. Your verification code will be checked when you submit.',
            'Reset password',
          ),
        };
        return AuthScreenLayout(
          title: title,
          subtitle: subtitle,
          formFields: [
            Text(
              'Step ${step.index + 1} of 3',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const SizedBox(height: 16),
            if (step == _ResetStep.email)
              Form(
                key: _emailForm,
                child: AuthTextField(
                  label: 'Work Email',
                  hint: 'you@company.com',
                  icon: Icons.email_outlined,
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  validator: AuthValidators.email,
                ),
              ),
            if (step == _ResetStep.code)
              Form(
                key: _codeForm,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AuthTextField(
                      label: 'Verification code',
                      hint: '000000',
                      icon: Icons.lock_outline,
                      controller: _otp,
                      keyboardType: TextInputType.number,
                      validator: AuthValidators.otp,
                    ),
                    TextButton(
                      onPressed: state.busy || seconds > 0
                          ? null
                          : () {
                              _otp.clear();
                              context.read<ForgotPasswordCubit>().sendCode(
                                state.email!,
                              );
                            },
                      child: Text(
                        seconds > 0
                            ? 'Resend code in ${seconds}s'
                            : 'Resend code',
                      ),
                    ),
                  ],
                ),
              ),
            if (step == _ResetStep.password)
              Form(
                key: _passwordForm,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AuthTextField(
                      label: 'New password',
                      hint: 'Enter new password',
                      icon: Icons.lock_outline,
                      controller: _password,
                      isPassword: true,
                      validator: AuthValidators.signupPassword,
                    ),
                    const SizedBox(height: 16),
                    AuthTextField(
                      label: 'Confirm password',
                      hint: 'Repeat new password',
                      icon: Icons.lock_outline,
                      controller: _confirmation,
                      isPassword: true,
                      validator: (value) => value == _password.text
                          ? AuthValidators.signupPassword(value)
                          : 'Passwords do not match',
                    ),
                    TextButton(
                      onPressed: state.busy ? null : _backToCode,
                      child: const Text('Change verification code'),
                    ),
                  ],
                ),
              ),
          ],
          submitButton: AuthButton(
            label: label,
            isLoading: state.busy,
            onPressed: state.busy ||
                    (step == _ResetStep.email && seconds > 0)
                ? null
                : () => _submit(state),
          ),
          footer: AuthFooter(
            question: 'Remember your password?',
            actionLabel: 'Back to sign in',
            onAction: () {
              if (!state.busy) context.go(AppRoutes.login);
            },
          ),
        );
      },
    );
  }
}
