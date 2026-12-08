import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;

import '../../../data/repositories/live_meeting_repository.dart';
import '../../cubit/meeting_intelligence_controller.dart';

class MeetingParticipantsPanel extends StatefulWidget {
  const MeetingParticipantsPanel({
    super.key,
    required this.meetingId,
    required this.room,
    required this.repository,
    required this.intelligence,
  });

  final String meetingId;
  final lk.Room room;
  final LiveMeetingRepository repository;
  final MeetingIntelligenceController intelligence;

  @override
  State<MeetingParticipantsPanel> createState() =>
      _MeetingParticipantsPanelState();
}

class _MeetingParticipantsPanelState extends State<MeetingParticipantsPanel> {
  final Map<String, Map> _records = {};

  bool _busy = false;
  String? _error;

  bool get _canManage =>
      widget.repository.isCurrent &&
      widget.intelligence.capabilities?.canManageParticipants == true;

  @override
  void initState() {
    super.initState();

    widget.intelligence.addListener(_accessChanged);

    if (_canManage) {
      _load();
    }
  }

  void _accessChanged() {
    if (!mounted) return;

    if (!_canManage) {
      setState(_records.clear);
    } else {
      setState(() {});
    }
  }

  Future<void> _load() async {
    if (_busy || !_canManage) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    final records = <String, Map>{};

    try {
      final access = await widget.repository.capabilities(widget.meetingId);

      if (!access.canManageParticipants || !_canManage) {
        return;
      }

      var page = 1;

      while (page <= 100 && _canManage) {
        final response = await widget.repository.participants(
          widget.meetingId,
          page: page,
        );

        if (!mounted || !_canManage) return;

        final items = response['items'];
        final total = response['totalCount'];
        final size = response['pageSize'];

        if (items is! List ||
            total is! int ||
            total < 0 ||
            size is! int ||
            size <= 0 ||
            response['page'] != page) {
          throw const FormatException('Invalid participants page.');
        }

        for (final item in items) {
          if (item is! Map ||
              item['id'] is! String ||
              item['participantIdentity'] is! String ||
              item['isHost'] is! bool) {
            throw const FormatException('Invalid participant record.');
          }

          records[item['participantIdentity'] as String] = item;
        }

        if (page * size >= total) break;

        if (items.isEmpty || page == 100) {
          throw const FormatException('Incomplete participant list.');
        }

        page++;
      }

      if (!mounted || !_canManage) return;

      setState(() {
        _records
          ..clear()
          ..addAll(records);
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _records.clear();
          _error = 'Unable to verify participant management.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(lk.Participant participant, Map record) async {
    if (_busy ||
        !_canManage ||
        record['isHost'] != false ||
        record['removedAtUtc'] != null ||
        record['id'] is! String) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove participant?'),
        content: Text(
          '${participant.name} will be removed '
          'from this meeting.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (!mounted || confirmed != true || !_canManage) return;

    setState(() => _busy = true);

    String? failure;

    try {
      final access = await widget.repository.capabilities(widget.meetingId);

      if (!_canManage || !access.canManageParticipants) {
        return;
      }

      await widget.repository.removeParticipant(
        widget.meetingId,
        record['id'] as String,
      );
    } catch (_) {
      failure =
          'Removal could not be confirmed. '
          'Check the current participants.';
    } finally {
      if (mounted) {
        setState(() => _busy = false);

        await _load();

        if (mounted && failure != null) {
          setState(() => _error = failure);
        }
      }
    }
  }

  @override
  void dispose() {
    widget.intelligence.removeListener(_accessChanged);
    _records.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.room,
      builder: (context, _) {
        if (!widget.repository.isCurrent) {
          return const Center(child: Text('Meeting access unavailable.'));
        }

        final participants = <lk.Participant>[
          if (widget.room.localParticipant case final local?) local,
          ...widget.room.remoteParticipants.values,
        ];

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Participants (${participants.length})',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (_canManage)
                  IconButton(
                    tooltip: 'Refresh participant management',
                    onPressed: _busy ? null : _load,
                    icon: const Icon(Icons.refresh),
                  ),
              ],
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) Text(_error!),
            const SizedBox(height: 12),
            for (final participant in participants)
              _participantTile(participant),
          ],
        );
      },
    );
  }

  Widget _participantTile(lk.Participant participant) {
    final record = _records[participant.identity];

    final local = participant is lk.LocalParticipant;

    final name = participant.name.isNotEmpty ? participant.name : 'Participant';

    final canRemove =
        !local &&
        _canManage &&
        !_busy &&
        record != null &&
        record['isHost'] == false &&
        record['removedAtUtc'] == null;

    return Card(
      child: ListTile(
        leading: CircleAvatar(child: Text(name[0].toUpperCase())),
        title: Text(name),
        subtitle: Text(
          local
              ? 'You'
              : record?['isHost'] == true
              ? 'Host'
              : 'Connected',
        ),
        trailing: canRemove
            ? IconButton(
                tooltip: 'Remove participant',
                onPressed: () => _remove(participant, record),
                icon: const Icon(Icons.person_remove_outlined),
              )
            : null,
      ),
    );
  }
}
