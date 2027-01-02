import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:syntrace/core/theme/app_colors.dart';
import '../validators/auth_validators.dart';

/// A single editable OTP, rendered as six cells. One input keeps paste,
/// autofill, selection and backspace working without six focus controllers.
class AuthOtpField extends StatefulWidget {
  const AuthOtpField({
    super.key,
    required this.controller,
    this.label = 'Verification code',
    this.enabled = true,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final VoidCallback? onSubmitted;

  @override
  State<AuthOtpField> createState() => _AuthOtpFieldState();
}

class _AuthOtpFieldState extends State<AuthOtpField> {
  final _focus = FocusNode();
  static const _length = 6;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final accent = dark ? AppColors.brandBlue : AppColors.primary;
    final fill = dark ? AppColors.authInputDark : AppColors.authInputLight;
    return FormField<String>(
      initialValue: widget.controller.text,
      validator: (_) => AuthValidators.otp(widget.controller.text),
      builder: (field) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.label, style: theme.textTheme.labelMedium),
          const SizedBox(height: 8),
          Directionality(
            textDirection: TextDirection.ltr,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final gap = constraints.maxWidth < 280 ? 4.0 : 8.0;
                final height = constraints.maxWidth < 280 ? 48.0 : 54.0;
                return SizedBox(
                  height: height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      IgnorePointer(
                        child: ExcludeSemantics(
                          child: ValueListenableBuilder<TextEditingValue>(
                            valueListenable: widget.controller,
                            builder: (context, value, _) {
                              final position = value.selection.isValid
                                  ? value.selection.extentOffset
                                  : value.text.length;
                              final active = math.max(
                                0,
                                math.min(_length - 1, position),
                              );
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (var i = 0; i < _length; i++) ...[
                                    if (i > 0) SizedBox(width: gap),
                                    Expanded(
                                      child: DecoratedBox(
                                        key: ValueKey('otp-cell-$i'),
                                        decoration: BoxDecoration(
                                          color: fill,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          border: Border.all(
                                            color: field.hasError
                                                ? theme.colorScheme.error
                                                : _focus.hasFocus && i == active
                                                ? accent
                                                : theme.dividerColor,
                                            width:
                                                _focus.hasFocus && i == active
                                                ? 1.5
                                                : 1,
                                          ),
                                        ),
                                        child: Center(
                                          child: Text(
                                            i < value.text.length
                                                ? value.text[i]
                                                : '',
                                            style: theme.textTheme.titleLarge
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: theme
                                                      .colorScheme
                                                      .onSurface,
                                                ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                      Semantics(
                        label: widget.label,
                        child: TextField(
                          key: const ValueKey('otp-input'),
                          controller: widget.controller,
                          focusNode: _focus,
                          enabled: widget.enabled,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.done,
                          autofillHints: const [AutofillHints.oneTimeCode],
                          autocorrect: false,
                          enableSuggestions: false,
                          showCursor: false,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(_length),
                          ],
                          // The visible digits are painted by the six cells above.
                          // Keep the real editable input available for assistive
                          // technology, platform selection, paste and autofill.
                          style: const TextStyle(
                            color: Colors.transparent,
                            fontSize: 18,
                          ),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            disabledBorder: InputBorder.none,
                            filled: false,
                            contentPadding: EdgeInsets.zero,
                          ),
                          onChanged: field.didChange,
                          onSubmitted: (_) => widget.onSubmitted?.call(),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (field.hasError) ...[
            const SizedBox(height: 6),
            Text(
              field.errorText!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
