import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../utils/chat_composer_policy.dart';

import 'package:syntrace/core/theme/app_colors.dart';

class ChatInput extends StatefulWidget {
  final Future<bool> Function(String, List<String>) onSend;
  final bool enabled;
  final VoidCallback? onStopTyping;
  final String stopTooltip;

  final String hintText;
  const ChatInput({
    super.key,
    required this.onSend,
    this.enabled = true,
    this.onStopTyping,
    this.stopTooltip = 'Stop typing animation',
    this.hintText = 'Ask Jarvis about your workspace...',
  });

  @override
  State<ChatInput> createState() => ChatInputState();
}

class ChatInputState extends State<ChatInput> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final _inputScroll = ScrollController();
  bool _hasText = false;
  bool _submitting = false;
  List<String> _quotedTexts = [];

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final hasText = _controller.text.trim().isNotEmpty;
      if (mounted && _hasText != hasText) {
        setState(() => _hasText = hasText);
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    _inputScroll.dispose();
    super.dispose();
  }

  void addQuote(String text) {
    final quote = text.trim().characters.take(1000).join();
    if (quote.isEmpty || _quotedTexts.contains(quote)) return;
    final total = _quotedTexts.fold<int>(0, (sum, item) => sum + item.length);
    final remaining = (4000 - total).clamp(0, 1000).toInt();
    if (_quotedTexts.length >= 5 || remaining == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Remove an excerpt before adding another.'),
        ),
      );
      return;
    }
    var length = 0;
    final excerpt = quote.characters.takeWhile((character) {
      length += character.length;
      return length <= remaining;
    }).join();
    if (excerpt.isEmpty || _quotedTexts.contains(excerpt)) return;
    setState(() => _quotedTexts.add(excerpt));
    _focusNode.requestFocus();
  }

  void _removeQuote(int index) {
    setState(() {
      _quotedTexts.removeAt(index);
    });
  }

  Future<void> _handleSend() async {
    final text = _controller.text.trim();
    if (text.isEmpty || !widget.enabled || _submitting) return;

    if (text.length > 2000 ||
        _quotedTexts.length > 5 ||
        _quotedTexts.any((q) => q.trim().length > 1000) ||
        _quotedTexts.fold<int>(0, (sum, q) => sum + q.trim().length) > 4000) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Use up to 2,000 characters and 5 excerpts (1,000 each; 4,000 total).',
          ),
        ),
      );
      return;
    }
    final quotes = List<String>.of(_quotedTexts);
    setState(() => _submitting = true);
    try {
      final accepted = await widget.onSend(text, quotes);
      if (!mounted || !accepted) return;
      if (_controller.text.trim() == text) _controller.clear();
      if (_quotedTexts.length == quotes.length &&
          quotes.asMap().entries.every((e) => _quotedTexts[e.key] == e.value)) {
        setState(() => _quotedTexts = []);
      }
      _focusNode.requestFocus();
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  bool get _composing =>
      _controller.value.isComposingRangeValid &&
      !_controller.value.composing.isCollapsed;

  void _insertText(String text) {
    _controller.value = ChatComposerPolicy.insert(_controller.value, text);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!enter || _composing) return KeyEventResult.ignored;
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isShiftPressed) {
      _insertText('\n');
    } else if (widget.enabled && !_submitting && _hasText) {
      _handleSend();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canSend = _hasText && widget.enabled && !_submitting;
    final viewport = MediaQuery.sizeOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final narrow = viewport.width < 600 || viewport.height < 460;
    final quoteHeight = ((viewport.height - keyboard) * .18)
        .clamp(44.0, 112.0)
        .toDouble();

    final field = Focus(
      onKeyEvent: _handleKeyEvent,
      child: Scrollbar(
        controller: _inputScroll,
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          scrollController: _inputScroll,
          minLines: 1,
          maxLines: narrow ? (keyboard > 0 ? 2 : 3) : 5,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.send,
          onSubmitted: (_) {
            if (!_composing) _handleSend();
          },
          style: TextStyle(
            color: theme.colorScheme.onSurface,
            fontSize: 14,
          ),
          decoration: InputDecoration(
            hintText: widget.hintText,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 9,
            ),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
          ),
        ),
      ),
    );
    final action = widget.onStopTyping != null
        ? IconButton.filled(
            tooltip: widget.stopTooltip,
            onPressed: widget.onStopTyping,
            icon: const Icon(Icons.stop_rounded, size: 20),
            style: IconButton.styleFrom(
              backgroundColor: theme.colorScheme.primary,
              foregroundColor: theme.colorScheme.onPrimary,
            ),
          )
        : _buildSendButton(canSend, theme);

    final count = ValueListenableBuilder<TextEditingValue>(
      valueListenable: _controller,
      builder: (context, value, _) {
        final length = value.text.length;
        if (length < 1200) return const SizedBox.shrink();
        return Text(
          '$length/2000',
          style: TextStyle(
            fontSize: 10,
            color: length > 2000
                ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant,
          ),
        );
      },
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 5, 10, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_quotedTexts.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: theme.dividerColor.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.format_quote,
                          size: 16,
                          color: AppColors.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Replying to ${_quotedTexts.length} excerpt(s)',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove all excerpts',
                          onPressed: () => setState(() => _quotedTexts = []),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: quoteHeight),
                      child: SingleChildScrollView(
                        key: const ValueKey('chat-quote-preview'),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: _quotedTexts.asMap().entries.map((entry) {
                            return Chip(
                              label: Text(
                                entry.value,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                              deleteIcon: const Icon(Icons.close, size: 14),
                              onDeleted: () => _removeQuote(entry.key),
                              backgroundColor: theme.scaffoldBackgroundColor,
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 6, vertical: narrow ? 3 : 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
              child: narrow
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [Expanded(child: field), action],
                    )
                  : Column(
                      children: [
                        field,
                        Row(
                          children: [
                            const SizedBox(width: 8),
                            Icon(Icons.verified_user_outlined,
                                size: 15, color: theme.colorScheme.primary),
                            const SizedBox(width: 5),
                            const Expanded(
                              child: Text('Workspace access', maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 11)),
                            ),
                            count,
                            const SizedBox(width: 8),
                            action,
                          ],
                        ),
                      ],
                    ),
            ),
            if (narrow) Align(alignment: Alignment.centerRight, child: count),
            const SizedBox(height: 5),
            Text(
              'Jarvis can make mistakes. Verify important information.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSendButton(bool canSend, ThemeData theme) {
    return Material(
      color: Colors.transparent,
      child: IconButton.filled(
        tooltip: 'Send message',
        onPressed: canSend ? _handleSend : null,
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          backgroundColor: theme.colorScheme.primary,
          foregroundColor: theme.colorScheme.onPrimary,
        ),
        icon: const Icon(Icons.arrow_upward_rounded, size: 22),
      ),
    );
  }
}
