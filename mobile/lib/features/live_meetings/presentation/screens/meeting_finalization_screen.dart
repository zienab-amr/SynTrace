import 'dart:async';

import 'package:flutter/material.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/services/current_user_service.dart';
import 'package:syntrace/features/meetings/presentation/screens/meeting_contract_screen.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';

import '../../data/models/live_meeting_room.dart';
import '../../data/repositories/live_meeting_repository.dart';

class MeetingFinalizationScreen extends StatefulWidget {
  const MeetingFinalizationScreen({super.key, required this.meetingId});

  final String meetingId;

  @override
  State<MeetingFinalizationScreen> createState() =>
      _MeetingFinalizationScreenState();
}

class _MeetingFinalizationScreenState extends State<MeetingFinalizationScreen> {
  late final LiveMeetingRepository _repository;

  StreamSubscription<dynamic>? _permissions;
  Timer? _poll;

  MeetingProcessingStatus? _status;
  LiveMeetingStatus? _meetingStatus;

  String? _sourceId;
  String? _error;

  bool _busy = false;
  bool _incomplete = false;
  bool _revoked = false;

  bool get _canReview =>
      !_revoked &&
      _repository.isCurrent &&
      MeetingContractRepository.enabled &&
      (PermissionRuntime.instance.cubit.allows('Meetings.ReadPending') ||
          PermissionRuntime.instance.cubit.allows('Meetings.ReadApproved'));

  @override
  void initState() {
    super.initState();

    _repository = LiveMeetingRepository();

    CurrentUserService.instance.userNotifier.addListener(_checkAccess);

    _permissions = PermissionRuntime.instance.cubit.stream.listen(
      (_) => _checkAccess(),
    );

    _load();
  }

  void _checkAccess() {
    if (!mounted || _revoked) return;

    if (!_repository.isCurrent) {
      _poll?.cancel();
      _repository.dispose();

      setState(() {
        _revoked = true;
        _sourceId = null;
        _status = null;
        _meetingStatus = null;
        _incomplete = false;
        _error = 'Meeting access changed.';
      });
    }
  }

  Future<void> _load() async {
    if (_busy || _revoked || !_repository.isCurrent) return;

    _poll?.cancel();

    setState(() {
      _busy = true;
      _error = null;
    });

    var pollAgain = false;

    try {
      final result = await _repository.finalization(widget.meetingId);

      if (!mounted || !_repository.isCurrent) return;

      if (result['meetingId'] != widget.meetingId ||
          result['captureIncomplete'] is! bool ||
          result['isBusy'] is! bool ||
          result['transcriptSequence'] is! int) {
        throw const FormatException('Invalid finalization state.');
      }

      final source = result['analysisSourceId'];

      if (source != null && (source is! String || source.trim().isEmpty)) {
        throw const FormatException('Invalid meeting analysis reference.');
      }

      final status = MeetingProcessingStatus.parse(result['processingStatus']);

      final roomStatus = LiveMeetingStatus.parse(result['meetingStatus']);

      setState(() {
        _status = status;
        _meetingStatus = roomStatus;
        _sourceId = source as String?;
        _incomplete = result['captureIncomplete'] as bool;

        if (result['error'] != null ||
            status == MeetingProcessingStatus.failed) {
          _error = 'Meeting analysis requires attention.';
        }
      });

      pollAgain =
          status != MeetingProcessingStatus.completed &&
          status != MeetingProcessingStatus.failed &&
          roomStatus != LiveMeetingStatus.cancelled &&
          roomStatus != LiveMeetingStatus.failed;
    } catch (_) {
      if (mounted) {
        setState(() {
          _sourceId = null;
          _error = 'Unable to confirm analysis status.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);

        if (pollAgain && !_revoked && _repository.isCurrent) {
          _poll = Timer(const Duration(seconds: 5), _load);
        }
      }
    }
  }

  Future<void> _openReview() async {
    final sourceId = _sourceId;

    if (!_canReview ||
        sourceId == null ||
        _status != MeetingProcessingStatus.completed) {
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MeetingContractScreen(
          initialMeetingId: sourceId,
          access: PermissionRuntime.instance.cubit.state,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _poll?.cancel();

    CurrentUserService.instance.userNotifier.removeListener(_checkAccess);

    _permissions?.cancel();
    _repository.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final completed = _status == MeetingProcessingStatus.completed;

    final terminalFailure =
        _status == MeetingProcessingStatus.failed ||
        _meetingStatus == LiveMeetingStatus.cancelled ||
        _meetingStatus == LiveMeetingStatus.failed;

    return Scaffold(
      appBar: AppBar(title: const Text('Meeting summary')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    completed
                        ? Icons.fact_check_outlined
                        : terminalFailure
                        ? Icons.error_outline
                        : Icons.auto_awesome,
                    size: 72,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 24),
                  Text(
                    _revoked
                        ? 'Meeting access unavailable'
                        : completed
                        ? 'Analysis complete'
                        : terminalFailure
                        ? 'Analysis unavailable'
                        : 'Preparing meeting analysis',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 16),
                  if (_status != null)
                    Text(
                      'Processing: ${_status!.name}',
                      textAlign: TextAlign.center,
                    ),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: LinearProgressIndicator(),
                    ),
                  if (_incomplete)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          'Transcript capture may be incomplete. '
                          'Review the evidence carefully before '
                          'approving requirements.',
                        ),
                      ),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(_error!, textAlign: TextAlign.center),
                    ),
                  if (!_revoked)
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _load,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh status'),
                    ),
                  if (completed && _sourceId != null && _canReview)
                    FilledButton.icon(
                      onPressed: _openReview,
                      icon: const Icon(Icons.fact_check),
                      label: const Text('Open meeting review'),
                    ),
                  if (completed && !_canReview)
                    const Text(
                      'Meeting review is unavailable for '
                      'this account or build configuration.',
                      textAlign: TextAlign.center,
                    ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Back to meetings'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
