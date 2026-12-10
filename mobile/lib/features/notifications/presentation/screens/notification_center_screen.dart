import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:syntrace/core/permissions/permission_cubit.dart';
import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/core/router/routes.dart';
import 'package:syntrace/shared/widgets/layouts/app_page_scaffold.dart';
import '../../data/notification_repository.dart';
import '../../data/services/notification_runtime.dart';

class NotificationCenterScreen extends StatefulWidget {
  const NotificationCenterScreen({super.key});
  @override
  State<NotificationCenterScreen> createState() =>
      _NotificationCenterScreenState();
}

class _NotificationCenterScreenState extends State<NotificationCenterScreen> {
  final _repository = NotificationRepository();
  StreamSubscription<void>? _live;
  bool _livePending = false;
  List<WorkspaceNotification> _items = [];
  int? _next;
  int _unread = 0;
  bool _busy = false;
  bool _unreadOnly = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _live = NotificationRuntime.instance.changes.listen((_) {
      if (!mounted) return;
      if (_busy) {
        _livePending = true;
      } else {
        unawaited(_load());
      }
    });
    _load();
  }

  @override
  void dispose() {
    unawaited(_live?.cancel());
    super.dispose();
  }

  Future<void> _load({bool more = false}) => _run(() async {
    final page = await _repository.list(
      offset: more ? _next! : 0,
      isRead: _unreadOnly ? false : null,
    );
    if (!mounted) return;
    setState(() {
      _items = more ? [..._items, ...page.items] : page.items;
      _next = page.nextOffset;
      _unread = page.unreadCount;
    });
  });

  Future<void> _run(Future<void> Function() work) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } on NotificationFailure catch (e) {
      if (mounted) {
        setState(
          () => _error = e.traceId == null
              ? e.message
              : '${e.message}\nReference: ${e.traceId}',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Unable to load notifications. Refresh and try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_livePending) {
          _livePending = false;
          unawaited(_load());
        }
      }
    }
  }

  Future<void> _write(Future<void> Function() write) async {
    await _run(write);
    if (mounted) {
      final error = _error;
      await _load();
      if (mounted && error != null) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = context.watch<PermissionCubit>().state;
    return AppPageScaffold(
      title: 'Notifications',
      subtitle: 'Your workspace updates',
      scrollable: false,
      maxContentWidth: 720,
      child: Column(
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('$_unread unread'),
              FilterChip(
                label: const Text('Unread only'),
                selected: _unreadOnly,
                onSelected: _busy
                    ? null
                    : (v) {
                        setState(() => _unreadOnly = v);
                        _load();
                      },
              ),
              TextButton(
                onPressed: _busy ? null : () => _write(_repository.readAll),
                child: const Text('Mark all read'),
              ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: _busy ? null : () => _load(),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _load(),
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  if (!_busy && _items.isEmpty && _error == null)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No notifications'),
                    ),
                  for (final n in _items)
                    ListTile(
                      leading: Icon(
                        n.changesAccess
                            ? Icons.security
                            : n.opensHistory
                            ? Icons.chat_bubble_outline
                            : Icons.notifications_outlined,
                      ),
                      title: Text(
                        n.title,
                        style: TextStyle(
                          fontWeight: n.isRead
                              ? FontWeight.normal
                              : FontWeight.bold,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(n.description),
                          Text(n.source),
                          if (n.opensHistory &&
                              access.allows('Assistant.ReadHistory'))
                            TextButton(
                              onPressed: () {
                                if (context.read<PermissionCubit>().allows(
                                  'Assistant.ReadHistory',
                                )) {
                                  context.push('${AppRoutes.chat}?history=1');
                                }
                              },
                              child: const Text('Open assistant history'),
                            ),
                          if (n.changesAccess)
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => PermissionRuntime.instance.refresh(),
                              child: const Text('Refresh access'),
                            ),
                        ],
                      ),
                      trailing: IconButton(
                        tooltip: n.isRead ? 'Mark unread' : 'Mark read',
                        icon: Icon(
                          n.isRead
                              ? Icons.mark_email_unread_outlined
                              : Icons.done,
                        ),
                        onPressed: _busy
                            ? null
                            : () => _write(
                                () => _repository.setRead(n.id, !n.isRead),
                              ),
                      ),
                    ),
                  if (_next != null)
                    TextButton(
                      onPressed: _busy ? null : () => _load(more: true),
                      child: const Text('Load more'),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
