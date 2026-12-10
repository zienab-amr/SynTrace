import 'package:flutter/material.dart';
import '../../data/notification_repository.dart';

class NotificationPreferencesView extends StatefulWidget {
  const NotificationPreferencesView({super.key});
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
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (v != null) ...[
          SwitchListTile(
            title: const Text('Jira'),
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
          SwitchListTile(
            title: const Text('GitHub'),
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
          SwitchListTile(
            title: const Text('Internal updates'),
            value: v.internalEnabled,
            onChanged: _busy
                ? null
                : (x) => _update(
                    NotificationPreferences(v.jiraEnabled, v.gitHubEnabled, x),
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
