import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// One-line composer: both the physical keyboard and the IME send action
/// delegate to the same guarded action owned by the caller.
class MeetingQuestionField extends StatelessWidget {
  const MeetingQuestionField({
    super.key,
    required this.controller,
    required this.onSend,
  });

  final TextEditingController controller;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
          onSend,
      const SingleActivator(
        LogicalKeyboardKey.numpadEnter,
        includeRepeats: false,
      ): onSend,
    },
    child: TextField(
      controller: controller,
      keyboardType: TextInputType.text,
      textInputAction: TextInputAction.send,
      onSubmitted: (_) => onSend(),
      maxLength: 400,
      maxLines: 1,
      decoration: const InputDecoration(
        hintText: 'Ask Jarvis...',
        border: OutlineInputBorder(),
      ),
    ),
  );
}
