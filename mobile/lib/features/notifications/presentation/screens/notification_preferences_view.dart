import 'package:syntrace/shared/widgets/design_system/workspace_motion.dart';
import 'package:material_ui/material_ui.dart';
import '../../data/notification_repository.dart';

class NotificationPreferencesView extends StatefulWidget {
  const NotificationPreferencesView({super.key, this.embedded = false});
  final bool embedded;
  @override
  State<NotificationPreferencesView> createState() =>
      _NotificationPreferencesViewState();
}

class _NotificationPreferencesViewState
    extends State<NotificationPreferencesView> {
  final _repository = NotificationRepository();
  NotificationPreferences? _value;
  bool _busy = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _update();
  }

  Future<void> _update([NotificationPreferences? value]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = value == null
          ? await _repository.preferences()
          : await _repository.savePreferences(value);
      if (mounted) setState(() => _value = result);
    } on NotificationFailure catch (e) {
      if (mounted) {
        setState(
          () => _error = e.traceId == null
              ? e.message
              : '${e.message}\nReference: ${e.traceId}',
        );
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to update preferences.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = _value;
    return ListView(
      shrinkWrap: widget.embedded,
      primary: widget.embedded ? false : null,
      physics: widget.embedded ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
      children: [
        Text(
          'Notification preferences',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        const Text(
          'Choose the workspace updates you want to receive. Changes are saved when confirmed by the server.',
        ),
        const SizedBox(height: 16),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (v != null) ...[
          WorkspaceArrival(
            index: 0,
            child: Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                secondary: MediaQuery.sizeOf(context).width < 390 ||
                        MediaQuery.textScalerOf(context).scale(14) > 18
                    ? null : Icon(Icons.task_alt_outlined),
                title: const Text('Jira'),
                subtitle: const Text('Updates from Jira'),
                value: v.jiraEnabled,
                onChanged: _busy
                    ? null
                    : (x) => _update(
                        NotificationPreferences(
                          x,
                          v.gitHubEnabled,
                          v.internalEnabled,
                        ),
                      ),
              ),
            ),
          ),
          WorkspaceArrival(
            index: 1,
            child: Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                secondary: MediaQuery.sizeOf(context).width < 390 ||
                        MediaQuery.textScalerOf(context).scale(14) > 18
                    ? null : Icon(Icons.code_rounded),
                title: const Text('GitHub'),
                subtitle: const Text('Updates from GitHub'),
                value: v.gitHubEnabled,
                onChanged: _busy
                    ? null
                    : (x) => _update(
                        NotificationPreferences(
                          v.jiraEnabled,
                          x,
                          v.internalEnabled,
                        ),
                      ),
              ),
            ),
          ),
          WorkspaceArrival(
            index: 2,
            child: Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                secondary: MediaQuery.sizeOf(context).width < 390 ||
                        MediaQuery.textScalerOf(context).scale(14) > 18
                    ? null : Icon(Icons.notifications_none_rounded),
                title: const Text('Internal updates'),
                subtitle: const Text('Updates from SynTrace'),
                value: v.internalEnabled,
                onChanged: _busy
                    ? null
                    : (x) => _update(
                        NotificationPreferences(v.jiraEnabled, v.gitHubEnabled, x),
                      ),
              ),
            ),
          ),
        ],
        TextButton(
          onPressed: _busy ? null : () => _update(),
          child: const Text('Refresh preferences'),
        ),
      ],
    );
  }
}
