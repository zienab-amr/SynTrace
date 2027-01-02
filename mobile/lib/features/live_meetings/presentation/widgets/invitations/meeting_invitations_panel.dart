import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../../../data/models/meeting_guest_link.dart';

import '../../../data/repositories/live_meeting_repository.dart';

class MeetingInvitationsPanel extends StatefulWidget {
  const MeetingInvitationsPanel({
    super.key,
    required this.meetingId,
    required this.repository,
  });

  final String meetingId;
  final LiveMeetingRepository repository;

  @override
  State<MeetingInvitationsPanel> createState() =>
      _MeetingInvitationsPanelState();
}

class _MeetingInvitationsPanelState extends State<MeetingInvitationsPanel> {
  static const _publicUrl = String.fromEnvironment('PUBLIC_REACT_URL');

  List<Map> _items = [];

  int _minutes = 60;
  int _uses = 1;
  int _page = 1;
  int _total = 0;

  bool _busy = false;
  String? _error;
  String? _link;

  LiveMeetingRepository get _api => widget.repository;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Uri? get _guestBase => MeetingGuestLink.parseOrigin(_publicUrl);

  Future<void> _authorize() async {
    final caps = await _api.capabilities(widget.meetingId);

    if (!_api.isCurrent || !caps.canManageInvitations) {
      throw const LiveMeetingException('Invitation management is restricted.');
    }
  }

  Future<void> _load() async {
    if (_busy || !_api.isCurrent) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      await _authorize();

      final result = await _api.invitations(widget.meetingId, page: _page);

      if (!mounted || !_api.isCurrent) return;

      final items = result['items'];
      final total = result['totalCount'];

      if (items is! List ||
          items.any((item) => item is! Map) ||
          total is! int ||
          total < 0) {
        throw const FormatException('Invalid invitations page.');
      }

      setState(() {
        _items = items.cast<Map>();
        _total = total;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _link = null;
          _items = [];
          _error = error is LiveMeetingException
              ? error.message
              : 'Unable to verify invitations.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() async {
    final base = _guestBase;

    if (_busy || !_api.isCurrent || base == null) return;

    setState(() {
      _busy = true;
      _error = null;
      _link = null;
    });

    try {
      await _authorize();

      final result = await _api.createInvitation(
        widget.meetingId,
        expiresInMinutes: _minutes,
        maxUses: _uses,
      );

      if (!mounted || !_api.isCurrent) return;

      final token = result['invitationToken'];

      if (token is! String || !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(token)) {
        throw const FormatException('Invalid invitation token.');
      }

      setState(() {
        _link = MeetingGuestLink.build(base, token);
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is LiveMeetingException
              ? error.message
              : 'Invitation creation was not confirmed.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _load();
      }
    }
  }

  Future<void> _revoke(String id) async {
    if (_busy || !_api.isCurrent) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Revoke invitation?'),
        content: const Text(
          'This invitation will no longer allow new guest joins.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );

    if (!mounted || confirmed != true || !_api.isCurrent) {
      return;
    }

    setState(() {
      _busy = true;
      _link = null;
      _error = null;
    });

    try {
      await _authorize();
      await _api.revokeInvitation(widget.meetingId, id);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is LiveMeetingException
              ? error.message
              : 'Revocation could not be confirmed.';
        });
      }
    } finally {
      if (mounted) {
        final previousError = _error;
        setState(() => _busy = false);
        await _load();

        if (mounted && previousError != null) {
          setState(() => _error = previousError);
        }
      }
    }
  }

  Future<void> _copy() async {
    final link = _link;

    if (link == null || !_api.isCurrent || _busy) return;

    try {
      await _authorize();

      if (!mounted || !_api.isCurrent || _link != link) return;

      await Clipboard.setData(ClipboardData(text: link));

      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Guest invitation copied.')));
    } catch (_) {
      if (mounted) {
        setState(() => _link = null);
      }
    }
  }

  Future<void> _share() async {
    final link = _link;
    if (link == null || !_api.isCurrent || _busy) return;
    setState(() => _busy = true);
    try {
      await _authorize();
      if (!mounted || !_api.isCurrent || _link != link) return;
      final render = context.findRenderObject();
      final origin = render is RenderBox && render.hasSize
          ? render.localToGlobal(Offset.zero) & render.size
          : null;
      await SharePlus.instance.share(
        ShareParams(text: link, sharePositionOrigin: origin),
      );
    } catch (_) {
      if (mounted) {
        // Do not log the exception: a sharing provider could include the URL.
        setState(
          () => _error =
              'Sharing unavailable. Use Copy guest link after verifying access.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_api.isCurrent) {
      return const Center(child: Text('Invitation access unavailable.'));
    }

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Invite a guest',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        const Text('Create a limited-use invitation for your client.'),
        const SizedBox(height: 20),
        if (_guestBase == null)
          const Card(child: Padding(
            padding: EdgeInsets.all(12),
            child: Text('Guest invitations are unavailable until the public guest website is deployed and the app is built with PUBLIC_REACT_URL. Contact your workspace administrator.'),
          )),
        Text('Expires in $_minutes minutes'),
        Slider(
          min: 5,
          max: 1440,
          divisions: 287,
          value: _minutes.toDouble(),
          onChanged: _busy || _guestBase == null
              ? null
              : (value) => setState(() => _minutes = value.round()),
        ),
        Text('Maximum uses: $_uses'),
        Slider(
          min: 1,
          max: 50,
          divisions: 49,
          value: _uses.toDouble(),
          onChanged: _busy || _guestBase == null
              ? null
              : (value) => setState(() => _uses = value.round()),
        ),
        FilledButton.icon(
          onPressed: _busy || _guestBase == null ? null : _create,
          icon: const Icon(Icons.person_add_alt_1),
          label: const Text('Generate invitation'),
        ),
        if (_link != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Copy this invitation now. Its token '
                    'cannot be retrieved later.',
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _copy,
                    icon: const Icon(Icons.copy),
                    label: const Text('Copy guest link'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _share,
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('Share guest link'),
                  ),
                ],
              ),
            ),
          ),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        const Divider(height: 32),
        Row(
          children: [
            const Expanded(child: Text('Previous invitations')),
            IconButton(
              tooltip: 'Refresh invitations',
              onPressed: _busy ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (_items.isEmpty && !_busy) const Text('No invitations available.'),
        for (final item in _items)
          Card(
            child: ListTile(
              title: Text(
                '${item['useCount']} / '
                '${item['maxUses']} uses',
              ),
              subtitle: Text(
                item['revokedAtUtc'] != null
                    ? 'Revoked'
                    : 'Expires: ${item['expiresAtUtc']}',
              ),
              trailing: item['revokedAtUtc'] == null && item['id'] is String
                  ? IconButton(
                      tooltip: 'Revoke invitation',
                      onPressed: _busy
                          ? null
                          : () => _revoke(item['id'] as String),
                      icon: const Icon(Icons.link_off),
                    )
                  : null,
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              onPressed: _busy || _page <= 1
                  ? null
                  : () {
                      setState(() => _page--);
                      _load();
                    },
              icon: const Icon(Icons.chevron_left),
            ),
            Text('Page $_page'),
            IconButton(
              onPressed: _busy || _page * 20 >= _total
                  ? null
                  : () {
                      setState(() => _page++);
                      _load();
                    },
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ],
    );
  }
}
