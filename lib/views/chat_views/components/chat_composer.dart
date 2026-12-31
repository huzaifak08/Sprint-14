import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/services/chat_voice_service.dart';
import 'package:digital_munshi/views/chat_views/components/chat_photo_widgets.dart';
import 'package:digital_munshi/views/chat_views/components/chat_voice_widgets.dart';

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

/// The bar at the bottom of a chat: reply/edit banner, attach button
/// (photo or product), text field, and send, or, with nothing typed, a mic
/// to hold for a voice message (slide left to cancel, up to lock).
class ChatComposer extends StatefulWidget {
  final ChatComposerController controller;
  final String Function(String uid) nameOf;
  final VoidCallback onSend;
  final VoidCallback onAttach;

  /// A finished voice message to send.
  final ValueChanged<VoiceRecording> onVoice;

  /// Recording started (stop playback, typing...).
  final VoidCallback? onRecordStart;

  const ChatComposer({
    super.key,
    required this.controller,
    required this.nameOf,
    required this.onSend,
    required this.onAttach,
    required this.onVoice,
    this.onRecordStart,
  });

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

enum _Rec { idle, holding, locked }

class _ChatComposerState extends State<ChatComposer> {
  static const _cancelAt = 110.0;
  static const _lockAt = 70.0;

  ChatVoiceRecorder? _recorder;
  _Rec _rec = _Rec.idle;
  Offset _drag = Offset.zero;
  final _lockLink = LayerLink();
  final _lockPortal = OverlayPortalController();

  @override
  void dispose() {
    final r = _recorder;
    if (r != null) {
      r.cancel().whenComplete(r.dispose);
    }
    super.dispose();
  }

  void _setIdle() {
    // Already hidden once locked; hiding again asserts.
    if (_lockPortal.isShowing) _lockPortal.hide();
    setState(() {
      _rec = _Rec.idle;
      _drag = Offset.zero;
    });
  }

  /// [locked]: goes on without holding the mic.
  Future<void> _start({bool locked = false}) async {
    if (_rec != _Rec.idle) return;
    HapticFeedback.mediumImpact();
    widget.onRecordStart?.call();
    final r = _recorder ??= ChatVoiceRecorder();
    r.onMaxLength = _finish;
    setState(() {
      _rec = locked ? _Rec.locked : _Rec.holding;
      _drag = Offset.zero;
    });
    if (!locked) _lockPortal.show();
    final ok = await r.start();
    if (!ok && mounted && _rec != _Rec.idle) {
      _setIdle();
      AppToast.error(
        r.denied
            ? 'Allow the microphone to send voice messages.'
            : "Couldn't start recording.",
      );
    }
  }

  void _move(LongPressMoveUpdateDetails d) {
    if (_rec != _Rec.holding) return;
    final o = d.offsetFromOrigin;
    if (o.dx <= -_cancelAt) {
      _cancel();
    } else if (o.dy <= -_lockAt) {
      HapticFeedback.heavyImpact();
      if (_lockPortal.isShowing) _lockPortal.hide();
      setState(() {
        _rec = _Rec.locked;
        _drag = Offset.zero;
      });
    } else {
      setState(
        () => _drag = Offset(
          o.dx.clamp(-_cancelAt, 0.0),
          o.dy.clamp(-_lockAt, 0.0),
        ),
      );
    }
  }

  void _onHoldStart(LongPressStartDetails _) => _start();

  void _onHoldEnd(LongPressEndDetails? _) {
    if (_rec == _Rec.holding) _finish();
  }

  static String get _howToRecord => isPhoneApp
      ? 'Hold to record, release to send.'
      : 'That was too short to send.';

  /// On a PC, Enter sends and Shift+Enter starts a new line; Esc drops the
  /// reply or the edit.
  Widget _withKeys(Widget field) {
    if (isPhoneApp) return field;
    final controller = widget.controller;
    void send() {
      if (controller.value.trim().isNotEmpty) widget.onSend();
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): send,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): send,
        if (controller.editing != null || controller.replyTo != null)
          const SingleActivator(LogicalKeyboardKey.escape): controller.cancel,
      },
      child: field,
    );
  }

  Future<void> _finish() async {
    if (_rec == _Rec.idle || !mounted) return;
    final r = _recorder!;
    _setIdle();
    final recording = await r.stop();
    if (recording == null) {
      if (!r.denied) AppToast.info(_howToRecord);
      return;
    }
    HapticFeedback.lightImpact();
    widget.onVoice(recording);
  }

  Future<void> _cancel() async {
    if (_rec == _Rec.idle) return;
    HapticFeedback.mediumImpact();
    _setIdle();
    await _recorder?.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = isGlass(theme);
    final field = glass
        ? Colors.white.withValues(alpha: 0.08)
        : theme.colorScheme.onSurface.withValues(alpha: 0.05);
    const accentGradient = LinearGradient(
      colors: [Color(0xFF0A84FF), Color(0xFF5E5CE6)],
    );
    final controller = widget.controller;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final editing = controller.editing;
        final reply = controller.replyTo;
        final canSend = controller.value.trim().isNotEmpty;
        final recording = _rec != _Rec.idle;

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
            title: 'Replying to ${widget.nameOf(reply.senderId)}',
            body: reply.text,
            onClose: controller.cancel,
            thumb: reply.thumb.isNotEmpty || reply.url.isNotEmpty
                ? ReplyThumb(reply: reply, size: 38)
                : null,
          );
        }

        // ---- left: attach + text field, or the recording bar
        Widget left;
        if (_rec == _Rec.holding) {
          left = _HoldingBar(
            recorder: _recorder!,
            drag: _drag.dx,
            cancelAt: _cancelAt,
          );
        } else if (_rec == _Rec.locked) {
          left = _LockedBar(recorder: _recorder!, onCancel: _cancel);
        } else {
          left = Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (editing == null) ...[
                _RoundButton(
                  tooltip: 'Send a photo or product',
                  icon: Icons.add_rounded,
                  background: field,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
                  onTap: widget.onAttach,
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  decoration: BoxDecoration(
                    color: field,
                    borderRadius: BorderRadius.circular(22),
                    border: glass
                        ? Border.all(
                            color: Colors.white.withValues(alpha: 0.10),
                          )
                        : null,
                  ),
                  child: _withKeys(
                    TextField(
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
              ),
            ],
          );
        }

        // ---- right: send/save, send a locked recording, or the mic. It
        // stays in one place in the tree, so a hold that started on the mic
        // keeps going while the bar around it changes.
        final onAccent = glass ? Colors.white : theme.colorScheme.onPrimary;
        Widget right;
        if (editing != null || canSend) {
          right = AnimatedScale(
            scale: canSend ? 1 : 0.86,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutBack,
            child: _RoundButton(
              tooltip: editing != null ? 'Save' : 'Send',
              icon: editing != null
                  ? Icons.check_rounded
                  : Icons.arrow_upward_rounded,
              gradient: canSend && glass ? accentGradient : null,
              background: canSend ? theme.colorScheme.primary : field,
              color: canSend
                  ? onAccent
                  : theme.colorScheme.onSurface.withValues(alpha: 0.35),
              onTap: canSend ? widget.onSend : null,
            ),
          );
        } else if (_rec == _Rec.locked) {
          right = _RoundButton(
            tooltip: 'Send voice message',
            icon: Icons.arrow_upward_rounded,
            gradient: glass ? accentGradient : null,
            background: theme.colorScheme.primary,
            color: onAccent,
            onTap: _finish,
          );
        } else {
          right = CompositedTransformTarget(
            link: _lockLink,
            child: OverlayPortal(
              controller: _lockPortal,
              overlayChildBuilder: (_) => Align(
                alignment: Alignment.topLeft,
                child: CompositedTransformFollower(
                  link: _lockLink,
                  targetAnchor: Alignment.topCenter,
                  followerAnchor: Alignment.bottomCenter,
                  offset: Offset(0, -14 + _drag.dy * 0.6),
                  child: _LockHint(progress: -_drag.dy / _lockAt),
                ),
              ),
              // A hold cut short (the permission question, a call) ends
              // like a release.
              child: Listener(
                onPointerCancel: (_) => _onHoldEnd(null),
                child: RawGestureDetector(
                  gestures: {
                    if (isPhoneApp)
                      LongPressGestureRecognizer:
                          GestureRecognizerFactoryWithHandlers<
                            LongPressGestureRecognizer
                          >(
                            () => LongPressGestureRecognizer(
                              duration: const Duration(milliseconds: 150),
                            ),
                            (r) => r
                              ..onLongPressStart = _onHoldStart
                              ..onLongPressMoveUpdate = _move
                              ..onLongPressEnd = _onHoldEnd,
                          ),
                    TapGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          TapGestureRecognizer
                        >(
                          TapGestureRecognizer.new,
                          // With a mouse, one click starts recording.
                          (r) => r.onTap = isPhoneApp
                              ? () => AppToast.info(_howToRecord)
                              : () => _start(locked: true),
                        ),
                  },
                  child: Transform.translate(
                    offset: Offset(_drag.dx, 0),
                    child: AnimatedScale(
                      scale: recording ? 1.3 : 1,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutBack,
                      child: _RoundButton(
                        tooltip: isPhoneApp
                            ? 'Hold to record'
                            : 'Record a voice message',
                        icon: Icons.mic_rounded,
                        gradient: recording && glass ? accentGradient : null,
                        background: recording
                            ? theme.colorScheme.primary
                            : field,
                        color: recording
                            ? onAccent
                            : theme.colorScheme.onSurface.withValues(
                                alpha: 0.75,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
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
                        Expanded(child: left),
                        const SizedBox(width: 8),
                        right,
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

/// While holding the mic: a blinking red mic, the time, and "slide to
/// cancel" that fades as you slide.
class _HoldingBar extends StatelessWidget {
  final ChatVoiceRecorder recorder;
  final double drag;
  final double cancelAt;

  const _HoldingBar({
    required this.recorder,
    required this.drag,
    required this.cancelAt,
  });

  @override
  Widget build(BuildContext context) {
    final faint = Theme.of(
      context,
    ).colorScheme.onSurface.withValues(alpha: 0.6);
    final left = (-drag / cancelAt).clamp(0.0, 1.0);
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const SizedBox(width: 8),
          const _Blink(
            child: Icon(Icons.mic_rounded, color: Color(0xFFFF453A)),
          ),
          const SizedBox(width: 6),
          _Elapsed(recorder: recorder),
          Expanded(
            child: Opacity(
              opacity: 1 - left,
              child: Transform.translate(
                offset: Offset(drag * 0.6, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.chevron_left_rounded, color: faint),
                    Text(
                      'Slide to cancel',
                      style: TextStyle(
                        color: faint,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Locked (hands-free): delete, the time, and the live waveform.
class _LockedBar extends StatelessWidget {
  final ChatVoiceRecorder recorder;
  final VoidCallback onCancel;
  const _LockedBar({required this.recorder, required this.onCancel});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Delete',
            onPressed: onCancel,
            icon: Icon(
              Icons.delete_outline_rounded,
              color: theme.colorScheme.error,
            ),
          ),
          const _Blink(
            child: Icon(Icons.circle, size: 10, color: Color(0xFFFF453A)),
          ),
          const SizedBox(width: 6),
          _Elapsed(recorder: recorder),
          const SizedBox(width: 10),
          Expanded(
            child: RecordingWaveform(
              levels: recorder.levels,
              color: isGlass(theme)
                  ? const Color(0xFF64D2FF)
                  : theme.colorScheme.primary,
            ),
          ),
          const SizedBox(width: 14),
        ],
      ),
    );
  }
}

/// "0:07", live.
class _Elapsed extends StatelessWidget {
  final ChatVoiceRecorder recorder;
  const _Elapsed({required this.recorder});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Duration>(
      valueListenable: recorder.elapsed,
      builder: (context, d, _) => Text(
        voiceClock(d.inMilliseconds),
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Fades its child in and out, like a recording light.
class _Blink extends StatefulWidget {
  final Widget child;
  const _Blink({required this.child});

  @override
  State<_Blink> createState() => _BlinkState();
}

class _BlinkState extends State<_Blink> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween(begin: 0.25, end: 1.0).animate(_c),
    child: widget.child,
  );
}

/// The lock above the mic while holding: slide up to it to lock.
class _LockHint extends StatelessWidget {
  final double progress;
  const _LockHint({required this.progress});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = progress.clamp(0.0, 1.0);
    return Material(
      elevation: 4,
      color: theme.colorScheme.surface,
      shape: const StadiumBorder(),
      child: SizedBox(
        width: 44,
        height: 84,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              p > 0.85 ? Icons.lock_rounded : Icons.lock_open_rounded,
              size: 22,
              color: Color.lerp(
                theme.colorScheme.onSurface.withValues(alpha: 0.6),
                theme.colorScheme.primary,
                p,
              ),
            ),
            const SizedBox(height: 6),
            Icon(
              Icons.keyboard_arrow_up_rounded,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
            ),
          ],
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onClose;

  /// A quoted photo, beside the text.
  final Widget? thumb;

  const _Banner({
    required this.icon,
    required this.title,
    required this.body,
    required this.onClose,
    this.thumb,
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
          if (thumb != null) ...[const SizedBox(width: 8), thumb!],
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
