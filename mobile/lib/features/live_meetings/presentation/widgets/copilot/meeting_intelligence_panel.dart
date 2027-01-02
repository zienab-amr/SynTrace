import 'meeting_evidence_reference.dart';
import 'meeting_question_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntrace/core/theme/app_theme_extension.dart';
import 'package:syntrace/core/theme/app_spacing.dart';

import '../../cubit/meeting_intelligence_controller.dart';

class MeetingIntelligencePanel extends StatefulWidget {
  const MeetingIntelligencePanel({super.key, required this.controller});

  final MeetingIntelligenceController controller;

  @override
  State<MeetingIntelligencePanel> createState() =>
      _MeetingIntelligencePanelState();
}

class _MeetingIntelligencePanelState extends State<MeetingIntelligencePanel> {
  final _question = TextEditingController();

  MeetingIntelligenceController get controller => widget.controller;

  @override
  void dispose() {
    _question.dispose();
    super.dispose();
  }

  Future<void> _sendQuestion() async {
    if (!mounted ||
        !controller.isCurrent ||
        !controller.canUseCopilot ||
        controller.acting ||
        controller.isBusy) {
      return;
    }
    final text = _question.text.trim();
    if (text.isEmpty || text.length > 400) return;
    final activeController = controller;
    await activeController.ask(text);
    if (mounted &&
        identical(controller, activeController) &&
        controller.isCurrent &&
        controller.canUseCopilot &&
        controller.lastAskResponseReceived &&
        controller.lastAskedQuestion == text &&
        _question.text.trim() == text) {
      _question.clear();
    }
  }

  String _offset(int milliseconds) {
    final seconds = milliseconds ~/ 1000;

    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
        '${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final theme = Theme.of(context);

        if (!controller.isCurrent) {
          return const Center(child: Text('Meeting access is unavailable.'));
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Icon(
                        Icons.auto_awesome_rounded,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Jarvis · Meeting intelligence',
                          style: theme.textTheme.titleMedium,
                        ),
                        Text(
                          controller.connected
                              ? 'Live updates connected'
                              : 'Updating automatically',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh intelligence',
                    onPressed: controller.loading || controller.acting
                        ? null
                        : controller.refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            if (controller.loading || controller.isBusy || controller.acting)
              const LinearProgressIndicator(),

            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (controller.canUseCopilot) ...[
                    _PanelNotice(
                      icon: Icons.insights_outlined,
                      message:
                          'Analyzed ${controller.analyzedSequence} / ${controller.transcriptSequence} transcript segments',
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (controller.awaitingAnalysis) ...[
                    const _PanelNotice(
                      icon: Icons.auto_awesome_outlined,
                      message: 'Jarvis is analyzing the conversation...',
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (controller.notice case final notice?) ...[
                    _PanelNotice(icon: Icons.info_outline, message: notice),
                    const SizedBox(height: 8),
                  ],
                  if (controller.error != null) ...[
                    _PanelNotice(
                      icon: Icons.error_outline,
                      message: controller.error!,
                      isError: true,
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (controller.canUseCopilot) ...[
                    Row(
                      children: [
                        const Icon(Icons.lock_outline, size: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Private Jarvis Copilot',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (!controller.awaitingAnalysis &&
                        controller.error == null &&
                        controller.suggestions.every((s) => s['done'] == true))
                      const _PanelNotice(
                        icon: Icons.check_circle_outline,
                        message: 'No pending suggestions.',
                      ),
                    for (final suggestion in controller.suggestions)
                      if (suggestion['done'] != true)
                        _SuggestionCard(
                          suggestion: suggestion,
                          busy: controller.acting || controller.isBusy,
                          onDismiss: () =>
                              controller.dismiss(suggestion['id'] as String),
                        ),
                    if (controller.lastAskedQuestion case final question?)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('You', style: theme.textTheme.titleSmall),
                              const SizedBox(height: 6),
                              SelectableText(question),
                              const SizedBox(height: 8),
                              Text(
                                controller.lastAskStatus ?? '',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (controller.answer case final answer?)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Latest available Jarvis answer',
                                style: theme.textTheme.titleSmall,
                              ),
                              const SizedBox(height: 8),
                              SelectableText(answer['text'] as String),
                              if (answer['quote'] is String)
                                Text(
                                  answer['quote'] as String,
                                  style: const TextStyle(
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              if (answer['lines'] is List)
                                Text(
                                  'Evidence lines: '
                                  '${(answer['lines'] as List).join(', ')}',
                                ),
                            ],
                          ),
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: controller.acting || controller.isBusy
                          ? null
                          : controller.wrapUp,
                      icon: const Icon(Icons.checklist),
                      label: const Text('Meeting wrap-up'),
                    ),
                    const Divider(height: 30),
                  ],
                  if (controller.canReadTranscript) ...[
                    Text('Live transcript', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 12),
                    if (controller.transcript.isEmpty)
                      const _PanelNotice(
                        icon: Icons.notes_rounded,
                        message: 'Waiting for consented transcript segments.',
                      ),
                    for (final segment in controller.transcript)
                      Container(
                        margin: const EdgeInsets.only(bottom: AppSpacing.md),
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: context.appColors.surfaceMuted,
                          border: Border.all(color: context.appColors.border),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                Text(
                                  segment['displayName'] as String,
                                  style: theme.textTheme.titleSmall,
                                ),
                                Text(
                                  _offset(segment['startOffsetMs'] as int),
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            SelectableText(
                              segment['text'] as String,
                              textDirection:
                                  RegExp(
                                    r'[\u0600-\u06FF]',
                                  ).hasMatch(segment['text'] as String)
                                  ? TextDirection.rtl
                                  : TextDirection.ltr,
                            ),
                          ],
                        ),
                      ),
                  ],
                  if (!controller.loading &&
                      !controller.canUseCopilot &&
                      !controller.canReadTranscript)
                    const Text('Meeting intelligence is restricted.'),
                ],
              ),
            ),
            if (controller.canUseCopilot)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: MeetingQuestionField(
                        controller: _question,
                        onSend: _sendQuestion,
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'Ask Jarvis',
                      onPressed: controller.acting || controller.isBusy
                          ? null
                          : _sendQuestion,
                      icon: const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({
    required this.suggestion,
    required this.busy,
    required this.onDismiss,
  });

  final Map<String, dynamic> suggestion;
  final bool busy;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final (label, icon, color) = switch (suggestion['kind']) {
      'missing' => (
        'Missing requirement',
        Icons.rule_folder_outlined,
        Colors.amber.shade700,
      ),
      'conflict' => ('Conflict', Icons.compare_arrows, theme.colorScheme.error),
      'risk' => ('Risk', Icons.warning_amber_rounded, theme.colorScheme.error),
      'reminder' => ('Reminder', Icons.history, theme.colorScheme.primary),
      'unverified' => (
        'Unverified',
        Icons.help_outline,
        theme.colorScheme.tertiary,
      ),
      'ask_client' => (
        'Ask the client',
        Icons.question_answer_outlined,
        theme.colorScheme.primary,
      ),
      _ => ('Suggestion', Icons.auto_awesome, theme.colorScheme.primary),
    };

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(color: color, fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss suggestion',
                  onPressed: busy ? null : onDismiss,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            SelectableText(suggestion['text'] as String),
            MeetingEvidenceReference(reference: suggestion['ref']),
            if (suggestion['quote'] is String &&
                (suggestion['quote'] as String).isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                suggestion['quote'] as String,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            if (suggestion['lines'] is List &&
                (suggestion['lines'] as List).isNotEmpty)
              Text(
                'Evidence lines: '
                '${(suggestion['lines'] as List).join(', ')}',
                style: theme.textTheme.labelSmall,
              ),
          ],
        ),
      ),
    );
  }
}

class _PanelNotice extends StatelessWidget {
  const _PanelNotice({
    required this.icon,
    required this.message,
    this.isError = false,
  });
  final IconData icon;
  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: isError ? colors.errorSurface : colors.surfaceMuted,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 18,
            color: isError ? colors.error : colors.textSecondary,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: context.appText.bodySmall?.copyWith(
                color: isError ? colors.error : colors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
