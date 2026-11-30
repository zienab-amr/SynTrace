import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/theme/app_colors.dart';
import 'package:syntrace/features/chat/data/models/chat_message.dart';
import 'package:syntrace/features/chat/data/models/chat_session.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_cubit.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_state.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_error_banner.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_history_drawer.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_input.dart';
import 'package:syntrace/features/chat/presentation/widgets/message_bubble.dart';
import 'package:syntrace/features/chat/presentation/widgets/typing_indicator.dart';

import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _scrollController = ScrollController();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _chatInputKey = GlobalKey<ChatInputState>();

  bool _isSidebarOpen = true;

  @override
  void initState() {
    super.initState();
    context.read<ChatCubit>().loadChat();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  bool _scrollScheduled = false;

  void _scrollToBottom({bool instant = false}) {
    if (_scrollScheduled) return;
    if (instant && _scrollController.hasClients &&
        _scrollController.position.extentAfter > 160) return;
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (instant || MediaQuery.disableAnimationsOf(context)) {
        position.jumpTo(position.maxScrollExtent);
      } else {
        position.animateTo(position.maxScrollExtent,
            duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ChatCubit, ChatState>(
      listener: (context, state) {
        if (state is ChatLoaded) {
          _scrollToBottom(instant: state.isStreaming);
        }
        if (state is ChatErrorState) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(state.message),
              backgroundColor: AppColors.error,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      },
      builder: (context, state) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 760;
            if (isWide) return _buildWebLayout(context, state);
            return _buildMobileLayout(context, state);
          },
        );
      },
    );
  }

  Widget _buildWebLayout(BuildContext context, ChatState state) {
    final sessions = state is ChatLoaded ? state.sessions : <ChatSession>[];
    final selectedId = state is ChatLoaded ? state.currentSessionId : null;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Row(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            width: _isSidebarOpen ? 280 : 0,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: 280,
                maxWidth: 280,
                child: _isSidebarOpen
                    ? ChatHistoryPanel(
                        sessions: sessions,
                        selectedId: selectedId,
                        onDelete: state is ChatLoaded && !state.isBusy
                            ? _confirmDelete : null,
                        onNewChat: () => context.read<ChatCubit>().newChat(),
                        onSessionTap: (session) =>
                            context.read<ChatCubit>().openSession(session),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
          Expanded(
            child: _buildChatArea(
              context,
              state,
              isMobile: false,
              showSidebarToggle: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileLayout(BuildContext context, ChatState state) {
    final sessions = state is ChatLoaded ? state.sessions : <ChatSession>[];
    final selectedId = state is ChatLoaded ? state.currentSessionId : null;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      drawer: Drawer(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        child: ChatHistoryPanel(
          sessions: sessions,
          selectedId: selectedId,
          onDelete: state is ChatLoaded && !state.isBusy
              ? _confirmDelete : null,
          onNewChat: () {
            context.read<ChatCubit>().newChat();
            Navigator.of(context).pop();
          },
          onSessionTap: (session) {
            context.read<ChatCubit>().openSession(session);
            Navigator.of(context).pop();
          },
        ),
      ),
      body: _buildChatArea(
        context,
        state,
        isMobile: true,
        showSidebarToggle: false,
      ),
    );
  }

  Widget _buildChatArea(
    BuildContext context,
    ChatState state, {
    required bool isMobile,
    required bool showSidebarToggle,
  }) {
    if (state is ChatLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (state is ChatErrorState) {
      return _buildErrorState(context, state.message);
    }

    if (state is! ChatLoaded) {
      return const SizedBox.shrink();
    }

    return Column(
      children: [
        _buildChatHeader(context, state, isMobile, showSidebarToggle),
        if (state.hasError)
          ChatErrorBanner(
            error: state.error!,
            onRetry:
                context.read<ChatCubit>().needsHistoryRefresh && !state.isBusy
                ? () => context.read<ChatCubit>().retryLastMessage()
                : null,
            onDismiss: context.read<ChatCubit>().needsHistoryRefresh
                ? null
                : () => context.read<ChatCubit>().dismissError(),
          ),
        Expanded(child: _buildMessages(context, state)),
        if (MeetingContractRepository.enabled &&
            state.messages.any((m) => m.meeting?['sessionId'] != null))
          Builder(
            builder: (context) {
              final meeting = state.messages
                  .lastWhere((m) => m.meeting?['sessionId'] != null)
                  .meeting!;
              if (meeting['ended'] == true) return const SizedBox.shrink();
              return Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.notes),
                    label: const Text('Add transcript'),
                    onPressed: state.isBusy
                        ? null
                        : () => _addTranscript(context),
                  ),
                  TextButton(
                    onPressed: state.isBusy
                        ? null
                        : () => context.read<ChatCubit>().sendMessage(
                            'End the meeting',
                          ),
                    child: const Text('Finish meeting'),
                  ),
                ],
              );
            },
          ),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: ChatInput(
              key: _chatInputKey,
              onSend: (text, quotes) => context.read<ChatCubit>().sendMessage(
                text,
                quotedExcerpts: quotes,
              ),
              enabled: context.read<ChatCubit>().canSend,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmDelete(ChatSession session) async {
    final cubit = context.read<ChatCubit>();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete conversation?'),
        content: Text('Delete "${session.title}" and its saved messages? This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(dialogContext).colorScheme.error,
                foregroundColor: Theme.of(dialogContext).colorScheme.onError),
            onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true || cubit.isClosed) return;
    final removed = await cubit.deleteConversation(session.id);
    if (!mounted) return;
    if (removed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Conversation deleted.')),
      );
    }
  }

  Future<void> _addTranscript(BuildContext context) async {
    String text = '';
    final cubit = context.read<ChatCubit>();
    final session = (cubit.state as ChatLoaded).currentSessionId;
    final part = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Add meeting transcript'),
          content: SingleChildScrollView(
            child: TextField(
              autofocus: true,
              minLines: 3,
              maxLines: 8,
              maxLength: 400000,
              decoration: const InputDecoration(
                labelText: 'Latest transcript excerpt',
              ),
              onChanged: (value) => update(() => text = value.trim()),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: text.isEmpty
                  ? null
                  : () => Navigator.pop(context, text),
              child: const Text('Get meeting help'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || part == null || cubit.state is! ChatLoaded) return;
    final current = cubit.state as ChatLoaded;
    if (current.isBusy || current.currentSessionId != session) return;
    await cubit.sendMessage('Review this meeting excerpt', transcript: part);
  }

  Widget _buildMessages(BuildContext context, ChatLoaded state) {
    if (state.isEmpty && !state.isSending) {
      return _buildEmptyState(context);
    }

    final lastMessage = state.messages.isNotEmpty ? state.messages.last : null;
    final showTyping =
        state.isSending &&
        (lastMessage == null || lastMessage.role == ChatRole.user);

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: state.messages.length + (showTyping ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == state.messages.length) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: const TypingIndicator(),
            ),
          );
        }

        final message = state.messages[index];

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: MessageBubble(
              key: ValueKey(message.id),
              message: message,
              onRetry: null,
              onDelete: null,
              onChoice:
                  context.read<ChatCubit>().canSend &&
                      !state.isBusy &&
                      index == state.messages.length - 1
                  ? (choice) {
                      context.read<ChatCubit>().selectChoice(
                        message.id,
                        choice,
                      );
                    }
                  : null,
              onEdit:
                  context.read<ChatCubit>().canSend &&
                      !state.isBusy &&
                      message.role == ChatRole.user &&
                      state.messages.any((m) => m.id == 'ai-${message.id}')
                  ? (newText) => context.read<ChatCubit>().editMessage(
                      message.id,
                      newText,
                    )
                  : null,
              onReply: (quotedText) {
                _chatInputKey.currentState?.addQuote(quotedText);
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _copyConversation(List<ChatMessage> messages) async {
    final transcript = messages
        .where((message) => message.content.trim().isNotEmpty)
        .map((message) {
          final speaker = message.role == ChatRole.user ? 'You' : 'SynTrace';
          final quotes = message.quotedExcerpts
              .map((quote) => '> $quote')
              .join('\n');
          return [
            '$speaker:',
            if (quotes.isNotEmpty) quotes,
            message.content,
          ].join('\n');
        })
        .join('\n\n');
    try {
      await Clipboard.setData(ClipboardData(text: transcript));
      // Successful copies do not show a toast.
    } on PlatformException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not copy the conversation')),
      );
    }
  }

  Widget _buildChatHeader(
    BuildContext context,
    ChatLoaded state,
    bool isMobile,
    bool showSidebarToggle,
  ) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          if (isMobile)
            IconButton(
              onPressed: () => _scaffoldKey.currentState?.openDrawer(),
              icon: Icon(
                Icons.menu,
                color: theme.colorScheme.onSurface,
                size: 22,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
          if (showSidebarToggle)
            IconButton(
              onPressed: () => setState(() => _isSidebarOpen = !_isSidebarOpen),
              icon: Icon(
                _isSidebarOpen ? Icons.menu_open : Icons.menu,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                size: 22,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
          if (isMobile || showSidebarToggle) const SizedBox(width: 12),
          Text(
            'AI Assistant',
            style: TextStyle(
              color: theme.colorScheme.onSurface,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          if (state.messages.any(
            (message) => message.content.trim().isNotEmpty,
          ))
            IconButton(
              tooltip: 'Copy conversation',
              icon: const Icon(Icons.copy_all_outlined, size: 20),
              onPressed: () => _copyConversation(state.messages),
            ),
          if (state.messages.isNotEmpty)
            IconButton(
              tooltip: 'New chat',
              onPressed: () => context.read<ChatCubit>().clearChat(),
              icon: Icon(
                Icons.add_comment_outlined,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                size: 20,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    AppColors.primary.withValues(alpha: 0.15),
                    AppColors.secondary.withValues(alpha: 0.15),
                  ],
                ),
              ),
              child: const Center(
                child: Icon(
                  Icons.auto_awesome,
                  color: AppColors.primary,
                  size: 36,
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'How can I help you?',
              style: TextStyle(
                color: theme.colorScheme.onSurface,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Ask me anything about your projects,\ncommits, bugs, or team.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                fontSize: 13,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 32),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children:
                  [
                    'Show recent project activity',
                    'Summarize open blockers',
                    'Show recent bugs',
                    'What changed recently?',
                    if (MeetingContractRepository.enabled) ...[
                      'Start a meeting',
                      'Which requirements have changed?',
                      'Which questions are still open on my project?',
                    ],
                  ].map((s) {
                    return _Suggestion(
                      text: s,
                      onTap: () => context.read<ChatCubit>().sendMessage(s),
                    );
                  }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(BuildContext context, String message) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: AppColors.error, size: 48),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => context.read<ChatCubit>().loadChat(),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
              ),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Suggestion extends StatelessWidget {
  final String text;
  final VoidCallback onTap;

  const _Suggestion({required this.text, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: theme.dividerColor.withValues(alpha: 0.5),
            ),
          ),
          child: Text(
            text,
            style: TextStyle(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.8),
              fontSize: 12,
            ),
          ),
        ),
      ),
    );
  }
}
