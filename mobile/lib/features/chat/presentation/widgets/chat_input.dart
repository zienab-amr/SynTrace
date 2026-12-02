import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../utils/chat_composer_policy.dart';
import 'package:syntrace/core/theme/app_colors.dart';

class ChatInput extends StatefulWidget {
  final Future<bool> Function(String, List<String>) onSend;
  final bool enabled;

  final String hintText;
  const ChatInput({
    super.key,
    required this.onSend,
    this.enabled = true,
    this.hintText = 'Ask about your engineering data...',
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
      if (hasText != _hasText) {
        setState(() => _hasText = hasText);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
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

  bool get _composing => _controller.value.isComposingRangeValid &&
      !_controller.value.composing.isCollapsed;

  void _insertText(String text) {
    _controller.value = ChatComposerPolicy.insert(_controller.value, text);
  }

  bool _pasting = false;

  Future<void> _pasteText() async {
    if (_pasting) return;
    _pasting = true;
    // Start clipboard read directly in the user's gesture (required on web).
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final text = data?.text;
      if (text == null || text.isEmpty) {
        _focusNode.requestFocus();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Device clipboard is empty. Copy text on this device first, or use long-press Paste.'),
        ));
        return;
      }
      _insertText(text);
      _focusNode.requestFocus();
    } catch (_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Clipboard access unavailable. Use Ctrl/Cmd+V or long-press Paste.'),
      ));
    } finally {
      _pasting = false;
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final enter = event.logicalKey == LogicalKeyboardKey.enter ||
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

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_quotedTexts.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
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
                        Text(
                          'Replying to ${_quotedTexts.length} excerpt(s)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppColors.primary,
                          ),
                        ),
                        const Spacer(),
                        InkWell(
                          onTap: () => setState(() => _quotedTexts = []),
                          child: Icon(
                            Icons.close,
                            size: 16,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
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
                  ],
                ),
              ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Focus(
                      onKeyEvent: _handleKeyEvent,
                      child: Scrollbar(
                        controller: _inputScroll,
                        thumbVisibility: true,
                        child: TextField(
                        controller: _controller,
                        focusNode: _focusNode,
                        scrollController: _inputScroll,
                        maxLines: 6,
                        minLines: 1,
                        keyboardType: TextInputType.multiline,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) { if (!_composing) _handleSend(); },
                        style: TextStyle(
                          color: theme.colorScheme.onSurface,
                          fontSize: 14,
                        ),
                        decoration: InputDecoration(
                          hintText: widget.hintText,
                          hintStyle: TextStyle(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.4,
                            ),
                            fontSize: 14,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Paste text',
                    onPressed: _pasteText,
                    icon: const Icon(Icons.content_paste_rounded, size: 19),
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  _buildSendButton(canSend, theme),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSendButton(bool canSend, ThemeData theme) {
    return Material(
      color: canSend ? AppColors.primary : Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: canSend ? _handleSend : null,
        customBorder: const CircleBorder(),
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: canSend
                ? null
                : theme.colorScheme.onSurface.withValues(alpha: 0.05),
          ),
          child: Icon(
            Icons.arrow_upward_rounded,
            color: canSend
                ? Colors.white
                : theme.colorScheme.onSurface.withValues(alpha: 0.3),
            size: 20,
          ),
        ),
      ),
    );
  }
}
