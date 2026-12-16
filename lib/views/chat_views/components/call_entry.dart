import 'package:flutter/material.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/views/chat_views/components/chat_common.dart';
import 'package:digital_munshi/views/chat_views/components/message_widgets.dart';

/// The arrow for a call entry, from my side: made, received or missed.
IconData callEntryIcon(ChatCall? call, {required bool mine}) {
  if (call == null) return Icons.call_rounded;
  if (call.missedFor(mine: mine)) return Icons.call_missed_rounded;
  if (mine) {
    return call.completed
        ? Icons.call_made_rounded
        : Icons.call_missed_outgoing_rounded;
  }
  return Icons.call_received_rounded;
}

/// A call's record in the chat, on the caller's side: "Outgoing call ·
/// 3:12", "Missed voice call", ... Tap to call back, long press for
/// Delete for me.
class CallEntryBubble extends StatelessWidget {
  final ChatMessage message;
  final bool mine;

  /// Null when calling back isn't possible (archived chat, not Android).
  final VoidCallback? onTap;
  final VoidCallback onLongPress;

  const CallEntryBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.onLongPress,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ChatColors.of(theme);
    final call = message.call;
    final missed = call?.missedFor(mine: mine) ?? false;
    final label = call?.labelFor(mine: mine) ?? 'Voice call';
    final accent = missed
        ? Colors.redAccent
        : (mine ? colors.mine : theme.colorScheme.primary);
    final border = colors.theirsBorder;

    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        child: Material(
          color: colors.theirs,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: border == null ? BorderSide.none : BorderSide(color: border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 9, 14, 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      callEntryIcon(call, mine: mine),
                      size: 19,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: missed ? Colors.redAccent : colors.onTheirs,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        chatClock(message.time),
                        style: TextStyle(fontSize: 11.5, color: colors.muted),
                      ),
                    ],
                  ),
                  if (onTap != null) ...[
                    const SizedBox(width: 14),
                    Icon(Icons.call_outlined, size: 20, color: colors.muted),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Call Sara?" before calling back from a call entry.
Future<bool> confirmCallBack(BuildContext context, String name) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(name.isEmpty ? 'Call back?' : 'Call $name?'),
      content: const Text('Start a voice call.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.call_rounded, size: 18),
          label: const Text('Call'),
        ),
      ],
    ),
  );
  return ok == true;
}
