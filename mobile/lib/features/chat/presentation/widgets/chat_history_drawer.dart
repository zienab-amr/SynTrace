import 'package:material_ui/material_ui.dart';
import 'package:syntrace/features/chat/data/models/chat_session.dart';
import 'package:syntrace/shared/widgets/logo_mark.dart';

import 'chat_history_preferences.dart';

class ChatHistoryPanel extends StatefulWidget {
  final List<ChatSession> sessions;
  final String? selectedId;
  final VoidCallback onNewChat;
  final Function(ChatSession) onSessionTap;
  final ValueChanged<ChatSession>? onDelete;
  final ChatHistoryPreferences? preferences;
  final ValueChanged<ChatSession>? onPin;
  final ValueChanged<ChatSession>? onRename;
  final ValueChanged<ChatSession>? onExport;
  const ChatHistoryPanel({
    super.key,
    required this.sessions,
    this.selectedId,
    required this.onNewChat,
    required this.onSessionTap,
    this.onDelete,
    this.preferences,
    this.onPin,
    this.onRename,
    this.onExport,
  });
  @override
  State<ChatHistoryPanel> createState() => _ChatHistoryPanelState();
}

class _ChatHistoryPanelState extends State<ChatHistoryPanel> {
  String _query = '';
  bool _onlyPinned = false;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final query = _query.trim().toLowerCase();
    String title(ChatSession s) => widget.preferences?.title(s) ?? s.title;
    bool pinned(ChatSession s) => s.isPinned;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    String group(ChatSession s) {
      if (pinned(s)) return 'PINNED';
      final date = s.lastMessageAt.toLocal();
      return !date.isBefore(today)
          ? 'TODAY'
          : !date.isBefore(yesterday)
          ? 'YESTERDAY'
          : 'EARLIER';
    }

    final groups = <String, List<ChatSession>>{
      for (final key in ['PINNED', 'TODAY', 'YESTERDAY', 'EARLIER'])
        key: <ChatSession>[],
    };
    for (final session in widget.sessions) {
      if (_onlyPinned && !pinned(session)) continue;
      if (query.isNotEmpty && !title(session).toLowerCase().contains(query) &&
          !(session.preview ?? '').toLowerCase().contains(query)) {
        continue;
      }
      groups[group(session)]!.add(session);
    }
    final rows = <(String, ChatSession?)>[
      for (final entry in groups.entries)
        if (entry.value.isNotEmpty) ...[
          (entry.key, null),
          for (final session in entry.value) (entry.key, session),
        ],
    ];

    return LayoutBuilder(
      builder: (context, bounds) => DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border(right: BorderSide(color: colors.outlineVariant)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: bounds.maxHeight * .64,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const LogoMark(size: 32),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Jarvis',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: colors.onSurface,
                                  ),
                                ),
                                Text(
                                  'Jarvis 5.1 · AI Assistant',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        onPressed: widget.onNewChat,
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('New conversation'),
                      ),
                      const SizedBox(height: 9),
                      TextField(
                        onChanged: (value) => setState(() => _query = value),
                        style: const TextStyle(fontSize: 12),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search, size: 18),
                          hintText: 'Search conversations',
                          isDense: true,
                        ),
                      ),
                      if (widget.preferences != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Wrap(
                            spacing: 6,
                            children: [
                              ChoiceChip(
                                label: const Text('All chats'),
                                selected: !_onlyPinned,
                                onSelected: (_) =>
                                    setState(() => _onlyPinned = false),
                              ),
                              ChoiceChip(
                                label: const Text('Pinned'),
                                selected: _onlyPinned,
                                onSelected: (_) => setState(() => _onlyPinned = true),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text(
                        query.isEmpty
                            ? 'No conversations yet'
                            : 'No matching conversations',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final (name, session) = rows[index];
                        if (session == null) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(8, 12, 8, 5),
                            child: Text(
                              name,
                              style: TextStyle(
                                fontSize: 10,
                                letterSpacing: .9,
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          );
                        }
                        return Padding(
                          key: ValueKey(session.id),
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Material(
                            color: session.id == widget.selectedId
                                ? colors.primary.withValues(alpha: .09)
                                : Colors.transparent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(9),
                              side: BorderSide(
                                color: session.id == widget.selectedId
                                    ? colors.primary.withValues(alpha: .24)
                                    : Colors.transparent,
                              ),
                            ),
                            child: ListTile(
                              dense: true,
                              minLeadingWidth: 18,
                              horizontalTitleGap: 7,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              leading: Icon(
                                pinned(session)
                                    ? Icons.push_pin_outlined
                                    : Icons.chat_bubble_outline,
                                size: 17,
                                color: session.id == widget.selectedId
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                              ),
                              title: Text(
                                title(session),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle:
                                  session.preview?.trim().isNotEmpty == true
                                  ? Text(
                                      session.preview!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 10),
                                    )
                                  : null,
                              onTap: () => widget.onSessionTap(session),
                              trailing:
                                  widget.onDelete != null ||
                                      widget.onPin != null ||
                                      widget.onRename != null ||
                                      widget.onExport != null
                                  ? PopupMenuButton<String>(
                                      tooltip: 'Conversation actions',
                                      onSelected: (action) {
                                        if (action == 'pin') {
                                          widget.onPin?.call(session);
                                        }
                                        if (action == 'rename') {
                                          widget.onRename?.call(session);
                                        }
                                        if (action == 'export') {
                                          widget.onExport?.call(session);
                                        }
                                        if (action == 'delete') {
                                          widget.onDelete?.call(session);
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        if (widget.onPin != null)
                                          PopupMenuItem(
                                            value: 'pin',
                                            child: Text(
                                              pinned(session)
                                                  ? 'Unpin conversation'
                                                  : 'Pin conversation',
                                            ),
                                          ),
                                        if (widget.onRename != null)
                                          const PopupMenuItem(
                                            value: 'rename',
                                            child: Text(
                                              'Rename conversation',
                                            ),
                                          ),
                                        if (widget.onExport != null)
                                          const PopupMenuItem(
                                            value: 'export',
                                            child: Text('Copy as Markdown'),
                                          ),
                                        if (widget.onDelete != null)
                                          const PopupMenuItem(
                                            value: 'delete',
                                            child: Text(
                                              'Delete conversation',
                                            ),
                                          ),
                                      ],
                                    )
                                  : null,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
