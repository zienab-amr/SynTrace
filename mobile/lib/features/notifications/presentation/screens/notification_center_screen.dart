import 'package:syntrace/shared/widgets/web_icon.dart';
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
import '../widgets/workspace_notification_card.dart';
import 'package:syntrace/shared/widgets/workspace_status_view.dart';

class NotificationCenterScreen extends StatelessWidget {
  const NotificationCenterScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final access = context.watch<PermissionCubit>().state;
    if (!access.allows('Notifications.Read')) {
      return const AppPageScaffold(
        title: 'Notifications',
        child: Center(child: Text('Notification access is restricted.')),
      );
    }
    return _NotificationList(key: ObjectKey(access.snapshot));
  }
}

class _NotificationList extends StatefulWidget {
  const _NotificationList({super.key});
  @override
  State<_NotificationList> createState() => _NotificationCenterScreenState();
}

class _NotificationCenterScreenState extends State<_NotificationList> {
  final _repository = NotificationRepository();
  StreamSubscription<void>? _live;
  bool _livePending = false;
  List<WorkspaceNotification> _items = [];
  int? _next;
  int _unread = 0;
  bool _hasLoaded = false;
  bool _busy = false;
  bool _unreadOnly = false;
  String? _source;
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
      source: _source,
    );
    if (!mounted) return;
    setState(() {
      _items = mergeNotifications([if (more) ..._items, ...page.items]);
      _next = page.nextOffset;
      _unread = page.unreadCount;
      _hasLoaded = true;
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
      maxContentWidth: 1040,
      onRefresh: () => _load(),
      bodySlivers: [
        SliverToBoxAdapter(
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_hasLoaded)
                      Text(
                        '$_unread unread across all sources',
                        style: Theme.of(context).textTheme.titleSmall,
                      )
                    else
                      const Text('Unread count unavailable'),
                    FilterChip(
                      label: const Text('Unread only'),
                      selected: _unreadOnly,
                      onSelected: _busy
                          ? null
                          : (v) {
                              setState(() {
                                _unreadOnly = v;
                                _items = [];
                                _next = null;
                              });
                              _load();
                            },
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _write(_repository.readAll),
                      child: Text(
                        _source == null
                            ? 'Mark all read'
                            : 'Mark all sources read',
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      onPressed: _busy ? null : () => _load(),
                      icon: const WebIcon(Icons.refresh),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final source in <String?>[
                      null,
                      'github',
                      'jira',
                      'internal',
                    ])
                      ChoiceChip(
                        label: Text(switch (source) {
                          'github' => 'GitHub',
                          'jira' => 'Jira',
                          'internal' => 'Internal',
                          _ => 'All sources',
                        }),
                        selected: _source == source,
                        onSelected: _busy
                            ? null
                            : (_) {
                                setState(() {
                                  _source = source;
                                  _items = [];
                                  _next = null;
                                });
                                _load();
                              },
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
        SliverList.builder(
          itemCount: _items.length + 1,
          itemBuilder: (context, index) {
            if (index == _items.length) {
              if (_next != null) {
                return TextButton(
                  onPressed: _busy ? null : () => _load(more: true),
                  child: const Text('Load more'),
                );
              }
              if (!_busy && _items.isEmpty && _error == null) {
                return WorkspaceStatusView(
                  title: _unreadOnly
                      ? 'No unread notifications'
                      : 'No notifications',
                  message: _unreadOnly
                      ? 'You are viewing unread updates only.'
                      : 'Workspace updates will appear here when available.',
                  icon: Icons.notifications_none_rounded,
                );
              }
              return const SizedBox.shrink();
            }
            final n = _items[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: WorkspaceNotificationCard(
                key: ValueKey(n.id),
                notification: n,
                onToggleRead: _busy
                    ? null
                    : () => _write(() => _repository.setRead(n.id, !n.isRead)),
                onOpenHistory:
                    n.opensHistory && access.allows('Assistant.ReadHistory')
                    ? () {
                        if (context.read<PermissionCubit>().allows(
                          'Assistant.ReadHistory',
                        )) {
                          context.push('${AppRoutes.chat}?history=1');
                        }
                      }
                    : null,
                onRefreshAccess: n.changesAccess && !_busy
                    ? () => PermissionRuntime.instance.refresh()
                    : null,
              ),
            );
          },
        ),
      ],
    );
  }
}
