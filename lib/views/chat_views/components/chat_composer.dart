import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/models/chat_model.dart';

/// What the composer is doing: typing, replying to a message, or editing one.
class ChatComposerController extends ChangeNotifier {
  final text = TextEditingController();
  final focus = FocusNode();

  ReplyRef? _replyTo;
  ChatMessage? _editing;

  ChatComposerController() {
    text.addListener(notifyListeners);
  }

  ReplyRef? get replyTo => _replyTo;
  ChatMessage? get editing => _editing;
  String get value => text.text;

  void startReply(ReplyRef reply) {
    _editing = null;
    _replyTo = reply;
    notifyListeners();
    focus.requestFocus();
  }

  void startEdit(ChatMessage message) {
    _replyTo = null;
    _editing = message;
    text.text = message.text;
    text.selection = TextSelection.collapsed(offset: message.text.length);
    notifyListeners();
    focus.requestFocus();
  }

  void cancel() {
    if (_editing != null) text.clear();
    _replyTo = null;
    _editing = null;
    notifyListeners();
  }

  void clear({bool keepFocus = false}) {
    text.clear();
    _replyTo = null;
    _editing = null;
    notifyListeners();
    if (!keepFocus) focus.unfocus();
  }

  @override
  void dispose() {
    text.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// The bar at the bottom of a chat: reply/edit banner, product button,
/// text field and send button.
class ChatComposer extends StatelessWidget {
  final ChatComposerController controller;
  final String Function(String uid) nameOf;
  final VoidCallback onSend;
  final VoidCallback onAttachProduct;

  const ChatComposer({
    super.key,
    required this.controller,
    required this.nameOf,
    required this.onSend,
    required this.onAttachProduct,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = isGlass(theme);
    final field = glass
        ? Colors.white.withValues(alpha: 0.08)
        : theme.colorScheme.onSurface.withValues(alpha: 0.05);

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final editing = controller.editing;
        final reply = controller.replyTo;
        final canSend = controller.value.trim().isNotEmpty;

        Widget? banner;
        if (editing != null) {
          banner = _Banner(
            icon: Icons.edit_rounded,
            title: 'Editing message',
            body: editing.text,
            onClose: controller.cancel,
          );
        } else if (reply != null) {
          banner = _Banner(
            icon: Icons.reply_rounded,
            title: 'Replying to ${nameOf(reply.senderId)}',
            body: reply.text,
            onClose: controller.cancel,
          );
        }

        return GlassBlur(
          borderRadius: BorderRadius.zero,
          child: Container(
            decoration: BoxDecoration(
              color: glass ? null : theme.scaffoldBackgroundColor,
              border: Border(
                top: BorderSide(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.06),
                ),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedSize(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      child: banner ?? const SizedBox(width: double.infinity),
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (editing == null)
                          _RoundButton(
                            tooltip: 'Share a product',
                            icon: Icons.inventory_2_outlined,
                            background: field,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.75,
                            ),
                            onTap: onAttachProduct,
                          ),
                        if (editing == null) const SizedBox(width: 8),
                        Expanded(
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 44),
                            decoration: BoxDecoration(
                              color: field,
                              borderRadius: BorderRadius.circular(22),
                              border: glass
                                  ? Border.all(
                                      color: Colors.white.withValues(
                                        alpha: 0.10,
                                      ),
                                    )
                                  : null,
                            ),
                            child: TextField(
                              controller: controller.text,
                              focusNode: controller.focus,
                              minLines: 1,
                              maxLines: 5,
                              maxLength: 4000,
                              textCapitalization: TextCapitalization.sentences,
                              keyboardType: TextInputType.multiline,
                              style: const TextStyle(fontSize: 15.5),
                              decoration: const InputDecoration(
                                hintText: 'Message',
                                counterText: '',
                                isDense: true,
                                filled: false,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        AnimatedScale(
                          scale: canSend ? 1 : 0.86,
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOutBack,
                          child: _RoundButton(
                            tooltip: editing != null ? 'Save' : 'Send',
                            icon: editing != null
                                ? Icons.check_rounded
                                : Icons.arrow_upward_rounded,
                            gradient: canSend && glass
                                ? const LinearGradient(
                                    colors: [
                                      Color(0xFF0A84FF),
                                      Color(0xFF5E5CE6),
                                    ],
                                  )
                                : null,
                            background: canSend
                                ? theme.colorScheme.primary
                                : field,
                            color: canSend
                                ? (glass
                                      ? Colors.white
                                      : theme.colorScheme.onPrimary)
                                : theme.colorScheme.onSurface.withValues(
                                    alpha: 0.35,
                                  ),
                            onTap: canSend ? onSend : null,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Banner extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onClose;

  const _Banner({
    required this.icon,
    required this.title,
    required this.body,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = isGlass(theme)
        ? const Color(0xFF64D2FF)
        : theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 0, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 18, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: accent,
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close_rounded, size: 20),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final Color background;
  final Gradient? gradient;
  final Color color;
  final VoidCallback? onTap;

  const _RoundButton({
    required this.tooltip,
    required this.icon,
    required this.background,
    required this.color,
    this.gradient,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: gradient == null ? background : null,
            gradient: gradient,
          ),
          child: Icon(icon, color: color, size: 22),
        ),
      ),
    );
  }
}
