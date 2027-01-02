import 'jira_creation_correlation_notice.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/jira_write/jira_metadata_review.dart';
import 'jira_preview_card.dart';

class JiraExplicitConfirmationDialog extends StatefulWidget {
  const JiraExplicitConfirmationDialog({
    super.key,
    required this.review,
    required this.isAllowed,
  });

  final JiraMetadataReview review;
  final bool Function() isAllowed;

  @override
  State<JiraExplicitConfirmationDialog> createState() =>
      _JiraExplicitConfirmationDialogState();
}

class _JiraExplicitConfirmationDialogState
    extends State<JiraExplicitConfirmationDialog> {
  String _typed = '';

  Timer? _timer;

  @override
  void initState() {
    super.initState();

    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;

      if (!widget.isAllowed() || !widget.review.canConfirmAt(DateTime.now())) {
        _typed = '';

        final route = ModalRoute.of(context);

        if (route?.isCurrent == true) {
          Navigator.of(context).pop();
        } else {
          setState(() {});
        }

        return;
      }

      setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _typed = '';
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isAllowed() || !widget.review.canConfirmAt(DateTime.now())) {
      return AlertDialog(
        title: const Text('Review unavailable'),
        content: const Text(
          'The review expired or access changed. '
          'Resolve live metadata again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      );
    }

    final review = widget.review;
    final requiredText = review.explicitConfirmationText;
    final colors = Theme.of(context).colorScheme;

    final containsDelete = review.actions.any(
      (action) => action.operation == 'delete',
    );

    final valid =
        requiredText != null &&
        _typed == requiredText &&
        widget.isAllowed() &&
        review.canConfirmAt(DateTime.now());

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: colors.error),
          const SizedBox(width: 10),
          const Expanded(child: Text('Explicit Jira confirmation')),
        ],
      ),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${review.totalActionsIncludingSubtasks} reviewed operations',
              ),
              JiraPreviewCard(
                preview: {
                  'actions': review.reviewedActions,
                  'totalActionsIncludingSubtasks':
                      review.totalActionsIncludingSubtasks,
                  'persisted': true,
                  'revision': review.revision,
                },
              ),
              for (final action in review.actions)
                if (action.issueKey != null)
                  ListTile(
                    title: Text(action.issueKey!),
                    subtitle: Text(
                      action.targetSummary ?? 'Target summary unavailable',
                    ),
                  ),
              if (review.creationCorrelationMarkerAdded)
                const JiraCreationCorrelationNotice(),
              if (containsDelete) ...[
                Text(
                  'Deletion cannot be undone through SynTrace.',
                  style: TextStyle(color: colors.error),
                ),
                const Text('Automatic subtask deletion is not supported.'),
              ],
              const SizedBox(height: 16),
              const Text('Type the exact confirmation text manually:'),
              const SizedBox(height: 8),
              Text(
                requiredText ?? 'Confirmation unavailable',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                autocorrect: false,
                enableSuggestions: false,
                enableInteractiveSelection: false,
                onChanged: (value) => setState(() => _typed = value),
                decoration: const InputDecoration(
                  labelText: 'Confirmation text',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'This saves confirmation only. It does not execute Jira changes.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: valid
              ? () {
                  if (widget.isAllowed() &&
                      review.canConfirmAt(DateTime.now()) &&
                      _typed == requiredText) {
                    Navigator.pop(context, _typed);
                  }
                }
              : null,
          child: const Text('Save confirmation'),
        ),
      ],
    );
  }
}
