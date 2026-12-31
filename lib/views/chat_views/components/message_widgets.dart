import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_media.dart';
import 'package:digital_munshi/views/chat_views/components/chat_common.dart';
import 'package:digital_munshi/views/chat_views/components/chat_file_widgets.dart';
import 'package:digital_munshi/views/chat_views/components/chat_photo_widgets.dart';
import 'package:digital_munshi/views/chat_views/components/chat_video_widgets.dart';
import 'package:digital_munshi/views/chat_views/components/chat_voice_widgets.dart';

/// Colours of the two sides of a conversation, per theme.
class ChatColors {
  final Gradient? mineGradient;
  final Color mine;
  final Color onMine;
  final Color theirs;
  final Color onTheirs;
  final Color? theirsBorder;
  final Color muted;

  /// Blue "read" ticks on my bubble: bright cyan on a dark bubble, deep
  /// blue on a light one, so they stand apart from the grey ones.
  Color get readTick => onMine.computeLuminance() > 0.5
      ? const Color(0xFF7DF9FF)
      : const Color(0xFF0B57D0);

  /// Read ticks on the dark pill over a photo or video.
  static const readOnPhoto = Color(0xFF53BDEB);

  const ChatColors._({
    this.mineGradient,
    required this.mine,
    required this.onMine,
    required this.theirs,
    required this.onTheirs,
    this.theirsBorder,
    required this.muted,
  });

  factory ChatColors.of(ThemeData theme) {
    final cs = theme.colorScheme;
    if (isGlass(theme)) {
      return ChatColors._(
        mineGradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0A84FF), Color(0xFF5E5CE6)],
        ),
        mine: const Color(0xFF0A84FF),
        onMine: Colors.white,
        theirs: Colors.white.withValues(alpha: 0.10),
        onTheirs: cs.onSurface,
        theirsBorder: Colors.white.withValues(alpha: 0.10),
        muted: cs.onSurface.withValues(alpha: 0.5),
      );
    }
    final dark = theme.brightness == Brightness.dark;
    return ChatColors._(
      mine: cs.primary,
      onMine: cs.onPrimary,
      theirs: dark ? const Color(0xFF1E1E1E) : Colors.white,
      onTheirs: cs.onSurface,
      theirsBorder: dark
          ? Colors.white10
          : Colors.black.withValues(alpha: 0.05),
      muted: cs.onSurface.withValues(alpha: 0.5),
    );
  }
}

/// One message: bubble, optional quote, time, edited label and ticks.
class MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final bool mine;

  /// First / last of a run from the same person (rounder corners, spacing).
  final bool firstInGroup;
  final bool lastInGroup;

  /// Name of whoever wrote the quoted message.
  final String Function(String uid) nameOf;
  final bool highlighted;
  final VoidCallback onLongPress;
  final VoidCallback? onQuoteTap;
  final VoidCallback? onProductTap;

  /// Opens the photo full screen.
  final VoidCallback? onPhotoTap;

  /// Plays the video full screen.
  final VoidCallback? onVideoTap;

  /// The chat this message is in (voice playback).
  final String chatId;

  /// The other's voice note started playing for the first time.
  final VoidCallback? onVoicePlayed;

  /// My message's ticks (null for theirs).
  final ChatTick? tick;

  const MessageBubble({
    super.key,
    required this.chatId,
    required this.message,
    required this.mine,
    required this.firstInGroup,
    required this.lastInGroup,
    required this.nameOf,
    required this.onLongPress,
    this.highlighted = false,
    this.onQuoteTap,
    this.onProductTap,
    this.onPhotoTap,
    this.onVoicePlayed,
    this.onVideoTap,
    this.tick,
  });

  /// Hero tag shared by a photo bubble and its full-screen view.
  static String photoHeroTag(String messageId) => 'chat-photo-$messageId';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ChatColors.of(theme);
    final fg = mine ? colors.onMine : colors.onTheirs;
    final maxWidth = MediaQuery.sizeOf(context).width * 0.78;

    const big = Radius.circular(20);
    const small = Radius.circular(6);
    // The sender's side is tucked in: a small bottom corner always, and a
    // small top corner inside a run of messages.
    final radius = BorderRadius.only(
      topLeft: !mine && !firstInGroup ? small : big,
      bottomLeft: mine ? big : small,
      topRight: mine && !firstInGroup ? small : big,
      bottomRight: mine ? small : big,
    );

    final deleted = message.isDeleted;
    final isProduct =
        message.type == ChatMessageType.product && message.product != null;
    final isVideo =
        message.type == ChatMessageType.video &&
        message.video != null &&
        !deleted;
    // Photos and videos share a layout: media edge to edge, caption below.
    final isPhoto =
        (message.type == ChatMessageType.image &&
            message.image != null &&
            !deleted) ||
        isVideo;
    final isVoice =
        message.type == ChatMessageType.voice &&
        message.voice != null &&
        !deleted;
    final isFile =
        message.type == ChatMessageType.file &&
        message.file != null &&
        !deleted;
    final hasText = message.text.isNotEmpty;

    Widget content;
    if (deleted) {
      content = _textWithMeta(
        context,
        fg,
        colors,
        italic: true,
        prefix: Icon(
          Icons.block_rounded,
          size: 15,
          color: fg.withValues(alpha: 0.6),
        ),
        text: mine ? 'You deleted this message' : 'This message was deleted',
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (message.replyTo != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ReplyQuote(
                reply: message.replyTo!,
                name: nameOf(message.replyTo!.senderId),
                onBubble: true,
                mine: mine,
                onTap: onQuoteTap,
              ),
            ),
          if (isProduct)
            Padding(
              padding: EdgeInsets.only(bottom: message.text.isNotEmpty ? 6 : 2),
              child: ProductShareCard(
                product: message.product!,
                onBubble: true,
                mine: mine,
                onTap: onProductTap,
              ),
            ),
          if (isVideo)
            Padding(
              padding: EdgeInsets.only(bottom: hasText ? 6 : 0),
              child: ChatVideoTile(
                media: ChatMediaRef.of(chatId, message)!,
                video: message.video!,
                borderRadius: BorderRadius.circular(16),
                onTap: onVideoTap,
                overlay: hasText
                    ? null
                    : PhotoMetaPill(
                        child: _Meta(
                          message: message,
                          tick: tick,
                          color: Colors.white,
                          readColor: ChatColors.readOnPhoto,
                        ),
                      ),
              ),
            )
          else if (isPhoto)
            Padding(
              padding: EdgeInsets.only(bottom: hasText ? 6 : 0),
              child: ChatPhoto(
                media: ChatMediaRef.of(chatId, message)!,
                image: message.image!,
                heroTag: photoHeroTag(message.id),
                borderRadius: BorderRadius.circular(16),
                onTap: onPhotoTap,
                // No caption: the time sits on the photo.
                overlay: hasText
                    ? null
                    : PhotoMetaPill(
                        child: _Meta(
                          message: message,
                          tick: tick,
                          color: Colors.white,
                          readColor: ChatColors.readOnPhoto,
                        ),
                      ),
              ),
            ),
          if (isVoice)
            VoiceMessageBody(
              chatId: chatId,
              message: message,
              mine: mine,
              foreground: fg,
              accent: mine
                  ? fg
                  : (isGlass(theme)
                        ? const Color(0xFF0A84FF)
                        : theme.colorScheme.primary),
              meta: _Meta(
                message: message,
                tick: tick,
                color: fg,
                readColor: colors.readTick,
              ),
              onFirstPlay: onVoicePlayed,
            )
          else if (isFile)
            DocumentMessageBody(
              media: ChatMediaRef.of(chatId, message)!,
              file: message.file!,
              mine: mine,
              foreground: fg,
              meta: _Meta(
                message: message,
                tick: tick,
                color: fg,
                readColor: colors.readTick,
              ),
            )
          else if (hasText)
            _textWithMeta(context, fg, colors, text: message.text)
          else if (!isPhoto)
            Align(
              alignment: Alignment.centerRight,
              child: _Meta(
                message: message,
                tick: tick,
                color: fg,
                readColor: colors.readTick,
              ),
            ),
        ],
      );
    }

    final bubble = AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: isPhoto
          ? EdgeInsets.fromLTRB(4, 4, 4, hasText ? 7 : 4)
          : isVoice
          ? const EdgeInsets.fromLTRB(6, 6, 10, 6)
          : isFile
          ? const EdgeInsets.fromLTRB(6, 6, 6, 6)
          : EdgeInsets.fromLTRB(
              isProduct || message.replyTo != null ? 6 : 12,
              isProduct || message.replyTo != null ? 6 : 8,
              isProduct || message.replyTo != null ? 6 : 12,
              7,
            ),
      decoration: BoxDecoration(
        color: highlighted
            ? Color.alphaBlend(
                theme.colorScheme.primary.withValues(alpha: 0.35),
                mine ? colors.mine : colors.theirs,
              )
            : (mine && colors.mineGradient != null
                  ? null
                  : (mine ? colors.mine : colors.theirs)),
        gradient: highlighted || !mine ? null : colors.mineGradient,
        borderRadius: radius,
        border: !mine && colors.theirsBorder != null
            ? Border.all(color: colors.theirsBorder!)
            : null,
        boxShadow: [
          if (!isGlass(theme) && theme.brightness == Brightness.light)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
        ],
      ),
      child: content,
    );

    return GestureDetector(
      onLongPress: () {
        HapticFeedback.mediumImpact();
        onLongPress();
      },
      onSecondaryTap: onLongPress, // a mouse
      child: bubble,
    );
  }

  /// Text with the time tucked into the last line's bottom-right corner.
  Widget _textWithMeta(
    BuildContext context,
    Color fg,
    ChatColors colors, {
    required String text,
    bool italic = false,
    Widget? prefix,
  }) {
    final metaWidth =
        58.0 +
        (message.isEdited ? 40 : 0) +
        (tick != null && !message.isDeleted ? 18 : 0);
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.only(
            left:
                message.replyTo != null ||
                    message.product != null ||
                    (message.image != null || message.video != null)
                ? 6
                : 0,
            right:
                message.replyTo != null ||
                    message.product != null ||
                    (message.image != null || message.video != null)
                ? 6
                : 0,
          ),
          child: Text.rich(
            TextSpan(
              children: [
                if (prefix != null) ...[
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: prefix,
                  ),
                  const TextSpan(text: ' '),
                ],
                TextSpan(text: text),
                WidgetSpan(child: SizedBox(width: metaWidth, height: 12)),
              ],
            ),
            style: TextStyle(
              color: italic ? fg.withValues(alpha: 0.7) : fg,
              fontSize: 15.5,
              height: 1.3,
              fontStyle: italic ? FontStyle.italic : FontStyle.normal,
            ),
          ),
        ),
        Positioned(
          right:
              message.replyTo != null ||
                  message.product != null ||
                  (message.image != null || message.video != null)
              ? 6
              : 0,
          bottom: 0,
          child: _Meta(
            message: message,
            tick: tick,
            color: fg,
            readColor: colors.readTick,
          ),
        ),
      ],
    );
  }
}

/// "edited 3:05 PM ✓✓" in the corner of a bubble.
class _Meta extends StatelessWidget {
  final ChatMessage message;

  /// My message's ticks (null for theirs).
  final ChatTick? tick;
  final Color color;
  final Color readColor;

  const _Meta({
    required this.message,
    required this.tick,
    required this.color,
    required this.readColor,
  });

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 10.5,
      color: color.withValues(alpha: 0.65),
      fontWeight: FontWeight.w500,
    );
    final tick = this.tick;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (message.isEdited) Text('edited  ', style: style),
        Text(chatClock(message.time), style: style),
        if (tick != null && !message.isDeleted) ...[
          const SizedBox(width: 3),
          MessageTicks(tick: tick, color: color, readColor: readColor),
        ],
      ],
    );
  }
}

/// WhatsApp-style ticks on my message: a clock while it waits on this
/// phone, one grey tick on the server, two grey on their phone, two blue
/// once read, and a red mark if the server refused it.
class MessageTicks extends StatelessWidget {
  final ChatTick tick;
  final Color color;
  final Color readColor;

  const MessageTicks({
    super.key,
    required this.tick,
    required this.color,
    required this.readColor,
  });

  @override
  Widget build(BuildContext context) {
    final grey = color.withValues(alpha: 0.7);
    final (icon, tint, label) = switch (tick) {
      ChatTick.pending => (Icons.schedule_rounded, grey, 'Sending'),
      ChatTick.failed => (
        Icons.error_outline_rounded,
        Theme.of(context).colorScheme.error,
        'Not sent',
      ),
      ChatTick.sent => (Icons.check_rounded, grey, 'Sent'),
      ChatTick.delivered => (Icons.done_all_rounded, grey, 'Delivered'),
      ChatTick.read => (Icons.done_all_rounded, readColor, 'Read'),
    };
    return Semantics(
      label: label,
      child: SizedBox(
        width: 15,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: Icon(
            icon,
            key: ValueKey(tick),
            size: icon == Icons.done_all_rounded ? 15 : 13,
            color: tint,
          ),
        ),
      ),
    );
  }
}

/// The quoted message above a reply, or above the composer.
class ReplyQuote extends StatelessWidget {
  final ReplyRef reply;
  final String name;

  /// Inside a bubble (tinted to the bubble) rather than above the composer.
  final bool onBubble;
  final bool mine;
  final VoidCallback? onTap;

  const ReplyQuote({
    super.key,
    required this.reply,
    required this.name,
    this.onBubble = false,
    this.mine = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = ChatColors.of(theme);
    final fg = onBubble && mine ? colors.onMine : theme.colorScheme.onSurface;
    final accent = onBubble && mine
        ? Colors.white
        : (isGlass(theme)
              ? const Color(0xFF64D2FF)
              : theme.colorScheme.primary);
    final isProduct = reply.type == ChatMessageType.product;
    final isPhoto = reply.type == ChatMessageType.image;
    final isVoice = reply.type == ChatMessageType.voice;
    final isVideo = reply.type == ChatMessageType.video;
    final isFile = reply.type == ChatMessageType.file;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: onBubble
              ? (mine
                    ? Colors.black.withValues(alpha: 0.16)
                    : theme.colorScheme.onSurface.withValues(alpha: 0.06))
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 3.5, color: accent),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 7, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name.isEmpty ? 'Message' : name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: accent,
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isProduct ||
                              isPhoto ||
                              isVoice ||
                              isVideo ||
                              isFile) ...[
                            Icon(
                              isPhoto
                                  ? Icons.photo_outlined
                                  : isVideo
                                  ? Icons.videocam_outlined
                                  : isVoice
                                  ? Icons.mic_rounded
                                  : isFile
                                  ? Icons.description_outlined
                                  : Icons.inventory_2_outlined,
                              size: 13,
                              color: fg.withValues(alpha: 0.7),
                            ),
                            const SizedBox(width: 4),
                          ],
                          Flexible(
                            child: Text(
                              reply.text,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: fg.withValues(alpha: 0.75),
                                fontSize: 13,
                                height: 1.25,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (reply.thumb.isNotEmpty || reply.url.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 5, 5, 5),
                  child: ReplyThumb(reply: reply),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A shared product: business, name, price and unit. Never stock or cost.
class ProductShareCard extends StatelessWidget {
  final SharedProduct product;
  final bool onBubble;
  final bool mine;
  final VoidCallback? onTap;

  const ProductShareCard({
    super.key,
    required this.product,
    this.onBubble = false,
    this.mine = false,
    this.onTap,
  });

  static String priceText(SharedProduct p) {
    final amount = NumberFormat.decimalPattern().format(p.price);
    final unit = p.unitType.isEmpty ? '' : ' / ${p.unitType}';
    return '${p.currency.isEmpty ? '' : '${p.currency} '}$amount$unit';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = isGlass(theme);
    final onMine = onBubble && mine;
    final fg = onMine ? Colors.white : theme.colorScheme.onSurface;
    final tile = onMine
        ? Colors.white.withValues(alpha: 0.16)
        : theme.colorScheme.onSurface.withValues(alpha: glass ? 0.07 : 0.04);

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 248,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: tile,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  Icons.storefront_rounded,
                  size: 13,
                  color: fg.withValues(alpha: 0.6),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    product.businessName.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      letterSpacing: 1,
                      fontWeight: FontWeight.w900,
                      color: fg.withValues(alpha: 0.6),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: onMine
                        ? LinearGradient(
                            colors: [
                              Colors.white.withValues(alpha: 0.35),
                              Colors.white.withValues(alpha: 0.15),
                            ],
                          )
                        : (glass
                              ? glassAccentGradient
                              : LinearGradient(
                                  colors: [
                                    theme.colorScheme.primary,
                                    theme.colorScheme.primary.withValues(
                                      alpha: 0.65,
                                    ),
                                  ],
                                )),
                  ),
                  child: Center(
                    child: Text(
                      product.title.isEmpty
                          ? '?'
                          : product.title.characters.first.toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: fg,
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        priceText(product),
                        style: TextStyle(
                          color: onMine
                              ? Colors.white
                              : (glass
                                    ? const Color(0xFF64D2FF)
                                    : theme.colorScheme.primary),
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (product.classification.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: fg.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  product.classification,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: fg.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// "Today" / "Yesterday" / date, centred between days.
class DayChip extends StatelessWidget {
  final DateTime day;
  const DayChip({super.key, required this.day});

  @override
  Widget build(BuildContext context) {
    return _CenterPill(
      child: Text(
        chatDayLabel(day),
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

/// "Sara set messages to disappear after 7 days".
class SystemNote extends StatelessWidget {
  final IconData icon;
  final String text;
  const SystemNote({
    super.key,
    required this.text,
    this.icon = Icons.timer_outlined,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(
      context,
    ).colorScheme.onSurface.withValues(alpha: 0.65);
    return _CenterPill(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: muted),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: muted, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

class _CenterPill extends StatelessWidget {
  final Widget child;
  const _CenterPill({required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 32),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: isGlass(theme)
                ? Colors.white.withValues(alpha: 0.08)
                : theme.colorScheme.onSurface.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(20),
          ),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Drag a message to the right to reply to it.
class SwipeToReply extends StatefulWidget {
  final Widget child;
  final VoidCallback onReply;
  final bool enabled;

  const SwipeToReply({
    super.key,
    required this.child,
    required this.onReply,
    this.enabled = true,
  });

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply>
    with SingleTickerProviderStateMixin {
  static const _trigger = 56.0;
  static const _max = 76.0;

  late final AnimationController _back = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  double _dx = 0;
  bool _armed = false;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  void _release() {
    if (_armed) widget.onReply();
    _armed = false;
    final from = _dx;
    final anim = Tween(
      begin: from,
      end: 0.0,
    ).animate(CurvedAnimation(parent: _back, curve: Curves.easeOutCubic));
    void tick() => setState(() => _dx = anim.value);
    anim.addListener(tick);
    _back.forward(from: 0).whenComplete(() => anim.removeListener(tick));
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final progress = (_dx / _trigger).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (d) {
        setState(() => _dx = (_dx + d.delta.dx).clamp(0.0, _max));
        final armed = _dx >= _trigger;
        if (armed && !_armed) HapticFeedback.selectionClick();
        _armed = armed;
      },
      onHorizontalDragEnd: (_) => _release(),
      onHorizontalDragCancel: _release,
      child: Stack(
        alignment: Alignment.centerLeft,
        // Full row width, so mine can sit on the right and theirs on the left.
        fit: StackFit.passthrough,
        children: [
          Positioned(
            left: 8,
            child: Opacity(
              opacity: progress,
              child: Transform.scale(
                scale: 0.6 + 0.4 * progress,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Theme.of(
                      context,
                    ).colorScheme.onSurface.withValues(alpha: 0.1),
                  ),
                  child: const Icon(Icons.reply_rounded, size: 18),
                ),
              ),
            ),
          ),
          Transform.translate(offset: Offset(_dx, 0), child: widget.child),
        ],
      ),
    );
  }
}

/// Name lookup for quotes, from user profiles.
String Function(String) chatNameLookup(WidgetRef ref, String me) =>
    (uid) => uid == me ? 'You' : chatNameOf(ref, uid);
