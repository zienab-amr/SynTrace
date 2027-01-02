import 'package:syntrace/core/permissions/permission_runtime.dart';
import 'package:syntrace/features/projects/presentation/cubit/projects_cubit.dart';
import '../../data/jira_write/jira_write_request.dart';
import '../jira_write/jira_write_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:syntrace/core/permissions/assistant_permission_policy.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/theme/app_colors.dart';
import 'package:syntrace/features/chat/data/models/chat_message.dart';
import 'package:syntrace/features/chat/data/models/chat_session.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_cubit.dart';
import 'package:syntrace/features/chat/presentation/cubit/chat_state.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_error_banner.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_history_drawer.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_history_preferences.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_input.dart';
import 'package:syntrace/features/chat/presentation/widgets/jarvis_welcome.dart';
import 'package:syntrace/features/chat/presentation/widgets/chat_sources_list.dart';
import 'package:syntrace/features/chat/data/models/chat_source_model.dart';
import 'package:syntrace/features/chat/presentation/widgets/message_bubble.dart';
import 'package:syntrace/features/chat/presentation/widgets/typing_indicator.dart';

import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, this.openHistory = false});
  final bool openHistory;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _scrollController = ScrollController();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _chatInputKey = GlobalKey<ChatInputState>();

  final _historyPreferences = ChatHistoryPreferences();

  bool _canUseHistoryAction(ChatSession session) {
    final cubit = context.read<ChatCubit>();
    final state = cubit.state;
    return cubit.canReadHistory &&
        state is ChatLoaded &&
        !state.isBusy &&
        state.sessions.any((item) => item.id == session.id);
  }

  Future<void> _togglePin(ChatSession session) async {
    if (!_canUseHistoryAction(session)) return;
    await context.read<ChatCubit>().setConversationPinned(
      session.id,
      !session.isPinned,
    );
  }

  Future<void> _renameHistory(ChatSession session) async {
    if (!_canUseHistoryAction(session)) return;
    var draft = _historyPreferences.title(session);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rename conversation'),
        content: TextFormField(
          initialValue: draft,
          onChanged: (value) => draft = value,
          maxLength: 80,
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, draft),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    if (!mounted || value == null || !_canUseHistoryAction(session)) return;
    await context.read<ChatCubit>().renameConversation(session.id, value);
  }

  Future<void> _exportHistory(ChatSession session) async {
    if (!_canUseHistoryAction(session)) return;
    final cubit = context.read<ChatCubit>();
    final markdown = await cubit.conversationMarkdown(session);
    if (!mounted || !_canUseHistoryAction(session)) return;
    try {
      if (markdown == null) throw StateError('Export unavailable.');
      await Clipboard.setData(ClipboardData(text: markdown));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Markdown copied to clipboard.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not export this conversation.')),
      );
    }
  }

  bool _isSidebarOpen = true;
  bool _sourcesOpen = false;

  @override
  void initState() {
    super.initState();
    context.read<ChatCubit>().loadChat();
    if (widget.openHistory) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && context.read<ChatCubit>().canReadHistory) {
          _scaffoldKey.currentState?.openDrawer();
        }
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  bool _scrollScheduled = false;
  String? _lastScrollSession;
  String? _lastScrollQuestion;

  void _scrollToBottom({bool instant = false, bool force = false}) {
    if (_scrollScheduled) return;
    if (!force &&
        _scrollController.hasClients &&
        _scrollController.position.extentAfter > 160) {
      return;
    }
    _scrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      if (instant || MediaQuery.disableAnimationsOf(context)) {
        position.jumpTo(position.maxScrollExtent);
      } else {
        position.animateTo(
          position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ChatCubit, ChatState>(
      listener: (context, state) {
        if (!context.read<ChatCubit>().canReadHistory ||
            state is ChatErrorState) {
          _historyPreferences.clear();
        } else if (state is ChatLoaded) {
          _historyPreferences.retain(state.sessions.map((item) => item.id));
        }
        if (state is ChatLoaded) {
          String? newestQuestion;
          for (final message in state.messages.reversed) {
            if (message.role == ChatRole.user) {
              newestQuestion = message.id;
              break;
            }
          }
          final force =
              _lastScrollSession != state.currentSessionId ||
              _lastScrollQuestion != newestQuestion;
          _lastScrollSession = state.currentSessionId;
          _lastScrollQuestion = newestQuestion;
          _scrollToBottom(instant: state.isStreaming, force: force);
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
            final isWide = constraints.maxWidth >= 850;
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
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 210),
            curve: Curves.easeInOut,
            width: _isSidebarOpen ? 248 : 0,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                minWidth: 248,
                maxWidth: 248,
                child: _isSidebarOpen
                    ? ChatHistoryPanel(
                        sessions: sessions,
                        selectedId: selectedId,
                        preferences: _historyPreferences,
                        onPin:
                            state is ChatLoaded &&
                                !state.isBusy &&
                                context.read<ChatCubit>().canReadHistory
                            ? _togglePin
                            : null,
                        onRename:
                            state is ChatLoaded &&
                                !state.isBusy &&
                                context.read<ChatCubit>().canReadHistory
                            ? _renameHistory
                            : null,
                        onExport:
                            state is ChatLoaded &&
                                !state.isBusy &&
                                context.read<ChatCubit>().canReadHistory
                            ? _exportHistory
                            : null,
                        onDelete:
                            context.read<ChatCubit>().canDeleteHistory &&
                                state is ChatLoaded &&
                                !state.isBusy
                            ? _confirmDelete
                            : null,
                        onNewChat: () {
                          setState(() => _sourcesOpen = false);
                          context.read<ChatCubit>().newChat();
                        },
                        onSessionTap: (session) {
                          setState(() => _sourcesOpen = false);
                          context.read<ChatCubit>().openSession(session);
                        },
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
          preferences: _historyPreferences,
          onPin:
              state is ChatLoaded &&
                  !state.isBusy &&
                  context.read<ChatCubit>().canReadHistory
              ? _togglePin
              : null,
          onRename:
              state is ChatLoaded &&
                  !state.isBusy &&
                  context.read<ChatCubit>().canReadHistory
              ? _renameHistory
              : null,
          onExport:
              state is ChatLoaded &&
                  !state.isBusy &&
                  context.read<ChatCubit>().canReadHistory
              ? _exportHistory
              : null,
          onDelete:
              context.read<ChatCubit>().canDeleteHistory &&
                  state is ChatLoaded &&
                  !state.isBusy
              ? _confirmDelete
              : null,
          onNewChat: () {
            setState(() => _sourcesOpen = false);
            context.read<ChatCubit>().newChat();
            Navigator.of(context).pop();
          },
          onSessionTap: (session) {
            setState(() => _sourcesOpen = false);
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

    return LayoutBuilder(
      builder: (context, bounds) {
        return Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: bounds.maxHeight * .42),
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  children: [
                    _buildChatHeader(context, state, isMobile, showSidebarToggle),
                    StreamBuilder(
                      stream: PermissionRuntime.instance.cubit.stream,
                      builder: (context, _) {
                        final allowed = JiraWritePolicy.canOpen(
                          PermissionRuntime.instance.cubit.allows,
                        );

                        if (!allowed) return const SizedBox.shrink();

                        return Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12, vertical: isMobile ? 2 : 6),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: OutlinedButton.icon(
                              icon: const Icon(Icons.edit_note),
                              label: const Text('Jira Write Mode'),
                              onPressed: state.isBusy
                                  ? null
                                  : () {
                                      Navigator.of(context).push<void>(
                                        MaterialPageRoute<void>(
                                          builder: (_) => BlocProvider(
                                            create: (_) => ProjectsCubit(),
                                            child: const JiraWriteScreen(),
                                          ),
                                        ),
                                      );
                                    },
                            ),
                          ),
                        );
                      },
                    ),
                    if (state.hasError)
                      ChatErrorBanner(
                        error: state.error!,
                        onRetry:
                            context.read<ChatCubit>().canReadHistory &&
                                context.read<ChatCubit>().needsHistoryRefresh &&
                                !state.isBusy
                            ? () => context.read<ChatCubit>().retryLastMessage()
                            : null,
                        onDismiss: context.read<ChatCubit>().needsHistoryRefresh
                            ? null
                            : () => context.read<ChatCubit>().dismissError(),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (!_sourcesOpen) return _buildMessages(context, state);
                  final sources = _visibleSources(state);
                  if (sources.isEmpty) return _buildMessages(context, state);
                  final panel = _buildSourcesPanel(context, sources);
                  if (constraints.maxWidth < 850) return panel;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _buildMessages(context, state)),
                      SizedBox(width: 285, child: panel),
                    ],
                  );
                },
              ),
            ),
            if (MeetingContractRepository.enabled &&
                state.messages.any((m) => m.meeting?['sessionId'] != null))
              Builder(
                builder: (context) {
                  final meeting = state.messages
                      .lastWhere((m) => m.meeting?['sessionId'] != null)
                      .meeting!;
                  if (meeting['ended'] == true) return const SizedBox.shrink();
                  return ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: bounds.maxHeight * .15),
                    child: SingleChildScrollView(
                      primary: false,
                      child: Wrap(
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
                      ),
                    ),
                  );
                },
              ),
            if (context.read<ChatCubit>().canUseAssistant)
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 800,
                    maxHeight: (bounds.maxHeight * .42).clamp(0.0, 360.0).toDouble(),
                  ),
                  child: SingleChildScrollView(
                    reverse: true,
                    primary: false,
                    child: ChatInput(
                      key: _chatInputKey,
                      onSend: (text, quotes) => context.read<ChatCubit>().sendMessage(
                        text,
                        quotedExcerpts: quotes,
                      ),
                      enabled: context.read<ChatCubit>().canSend,
                      onStopTyping: context.read<ChatCubit>().canCancelForeground
                          ? () => _cancelGeneration(context)
                          : state.isStreaming
                          ? context.read<ChatCubit>().stopTyping
                          : null,
                      stopTooltip: context.read<ChatCubit>().canCancelForeground
                          ? 'Stop generation'
                          : 'Stop typing animation',
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _confirmDelete(ChatSession session) async {
    final cubit = context.read<ChatCubit>();
    if (!cubit.canDeleteHistory) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete conversation?'),
        content: Text(
          'Delete "${session.title}" and its saved messages? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (!mounted ||
        accepted != true ||
        cubit.isClosed ||
        !cubit.canDeleteHistory) {
      return;
    }
    final removed = await cubit.deleteConversation(session.id);
    if (!mounted) return;
    if (removed) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Conversation deleted.')));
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

  Future<void> _cancelGeneration(
    BuildContext context, {
    String? answerId,
  }) async {
    final notice = await context.read<ChatCubit>().cancelGeneration(
      answerId: answerId,
    );
    if (!context.mounted || notice == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(notice)));
  }

  Widget _buildMessages(BuildContext context, ChatLoaded state) {
    if (state.isEmpty && !state.isSending) {
      return JarvisWelcome(
        onPrompt: context.read<ChatCubit>().canSend && !state.isBusy
            ? (prompt) {
                context.read<ChatCubit>().sendMessage(prompt);
              }
            : null,
      );
    }

    final lastMessage = state.messages.isNotEmpty ? state.messages.last : null;
    // Build this index once per settled conversation, not per visible bubble.
    final canEditTurns = !state.isBusy &&
        context.read<ChatCubit>().canSend &&
        context.read<ChatCubit>().canReadHistory &&
        !state.messages.any((m) => m.isWorking);
    final completedAnswers = <String>{
      if (canEditTurns)
        for (final item in state.messages)
          if (!item.isWorking && !item.hasError && !item.isCancelled)
            item.id,
    };
    final showTyping =
        state.isSending &&
        (lastMessage == null || lastMessage.role == ChatRole.user);

    return ListView.builder(
      controller: _scrollController,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
              onCancel:
                  message.isWorking &&
                      !state.isBusy &&
                      context.read<ChatCubit>().canUseAssistant
                  ? () => _cancelGeneration(context, answerId: message.id)
                  : null,
              onRetry:
                  message.role == ChatRole.ai &&
                      message.hasError &&
                      message.replyToQuestion != null &&
                      context.read<ChatCubit>().canSend &&
                      !state.isBusy
                  ? () {
                      context.read<ChatCubit>().retryFailedTurn(message.id);
                    }
                  : null,
              onDelete: null,
              onChoice:
                  context.read<ChatCubit>().canSend &&
                      !state.isBusy &&
                      !AssistantPermissionPolicy.isRedacted(message.content) &&
                      index == state.messages.length - 1
                  ? (choice) {
                      context.read<ChatCubit>().selectChoice(
                        message.id,
                        choice,
                      );
                    }
                  : null,
              onEdit:
                  canEditTurns &&
                      message.role == ChatRole.user &&
                      !AssistantPermissionPolicy.isRedacted(message.content) &&
                      completedAnswers.contains('ai-${message.id}')
                  ? (newText) => context.read<ChatCubit>().editMessage(
                      message.id,
                      newText,
                    )
                  : null,
              onReply:
                  context.read<ChatCubit>().canSend &&
                      !message.isWorking &&
                      !message.hasError &&
                      !message.isCancelled &&
                      !AssistantPermissionPolicy.isRedacted(message.content)
                  ? (quotedText) {
                      if (context.read<ChatCubit>().canSend) {
                        _chatInputKey.currentState?.addQuote(quotedText);
                      }
                    }
                  : null,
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

  List<ChatSourceModel> _visibleSources(ChatLoaded state) {
    return state.messages
        .where(
          (m) =>
              !m.isStreaming &&
              !AssistantPermissionPolicy.isRedacted(m.content),
        )
        .expand((m) => m.sources)
        .toSet()
        .toList(growable: false);
  }

  Widget _buildSourcesPanel(
    BuildContext context,
    List<ChatSourceModel> sources,
  ) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          left: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Cited records',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: 'Close sources',
                onPressed: () => setState(() => _sourcesOpen = false),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const Text('References returned for this conversation.'),
          ChatSourcesList(sources: sources),
        ],
      ),
    );
  }

  Widget _buildChatHeader(
    BuildContext context,
    ChatLoaded state,
    bool isMobile,
    bool showSidebarToggle,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final sources = _visibleSources(state);
    String title = 'New conversation';
    for (final session in state.sessions) {
      if (session.id == state.currentSessionId) {
        title = _historyPreferences.title(session);
        break;
      }
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            if (isMobile || showSidebarToggle)
              IconButton(
                tooltip: 'Conversation history',
                onPressed: () {
                  if (isMobile) {
                    _scaffoldKey.currentState?.openDrawer();
                  } else {
                    setState(() => _isSidebarOpen = !_isSidebarOpen);
                  }
                },
                icon: const Icon(Icons.view_sidebar_outlined, size: 21),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'JARVIS / 5.1',
                    style: TextStyle(
                      fontSize: 10,
                      letterSpacing: 1.1,
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      color: colors.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            if (!isMobile && MediaQuery.textScalerOf(context).scale(14) <= 18)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.verified_user_outlined,
                      size: 15,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 5),
                    const Text(
                      'Accessible workspace',
                      style: TextStyle(fontSize: 11),
                    ),
                  ],
                ),
              ),
            IconButton(
              tooltip: 'Sources (${sources.length})',
              onPressed: sources.isEmpty
                  ? null
                  : () => setState(() => _sourcesOpen = !_sourcesOpen),
              color: _sourcesOpen ? colors.primary : null,
              icon: const Icon(Icons.description_outlined, size: 20),
            ),
            if (state.messages.any((m) => m.content.trim().isNotEmpty))
              PopupMenuButton<String>(
                tooltip: 'Conversation actions',
                onSelected: (_) => _copyConversation(state.messages),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'copy',
                    child: Text('Copy conversation'),
                  ),
                ],
              ),
            if (context.read<ChatCubit>().canUseAssistant)
              IconButton.filled(
                tooltip: 'New conversation',
                onPressed: state.isBusy
                    ? null
                    : () {
                        setState(() => _sourcesOpen = false);
                        context.read<ChatCubit>().newChat();
                      },
                icon: const Icon(Icons.edit_outlined, size: 18),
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
