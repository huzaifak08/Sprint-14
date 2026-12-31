import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Coming back to the browser tab continues in the text field that was being
/// typed in.
///
/// Flutter takes the focus off the field when the tab or window is left, and
/// doesn't give it back: typing then does nothing. The Windows app doesn't
/// need this. Nor do phones, where only a tap opens the keyboard.
class KeepTyping extends StatefulWidget {
  final Widget child;
  const KeepTyping({super.key, required this.child});

  static bool get isNeeded =>
      kIsWeb &&
      defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS;

  @override
  State<KeepTyping> createState() => _KeepTypingState();
}

class _KeepTypingState extends State<KeepTyping> {
  late final AppLifecycleListener _lifecycle;

  /// The field being typed in, or the one that just lost the focus.
  EditableTextState? _field;
  TextSelection? _selection;

  /// Set while the tab is left.
  bool _away = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onInactive: () => _away = true,
      onResume: _back,
    );
    FocusManager.instance.addListener(_focusMoved);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_focusMoved);
    _lifecycle.dispose();
    super.dispose();
  }

  static EditableTextState? _focusedField() => FocusManager
      .instance
      .primaryFocus
      ?.context
      ?.findAncestorStateOfType<EditableTextState>();

  void _focusMoved() {
    if (_away) return;
    final field = _focusedField();
    if (field != null) {
      _field = field;
      return;
    }
    // Leaving the tab takes the focus away just before it's known that the
    // tab was left, so the field is forgotten a moment later.
    final left = _field;
    _selection = left?.textEditingValue.selection;
    Future.delayed(const Duration(milliseconds: 50), () {
      if (!_away && _field == left && _focusedField() == null) _field = null;
    });
  }

  void _back() {
    _away = false;
    final field = _field;
    // After the browser has put its own focus back.
    Future.delayed(Duration.zero, () {
      if (field == null || !field.mounted || _focusedField() != null) return;
      if (ModalRoute.of(field.context)?.isCurrent == false) return;
      final selection = _selection;
      field.requestKeyboard();
      if (selection == null || !selection.isValid) return;
      // Getting the focus can select everything, and typing would replace it.
      Future.delayed(Duration.zero, () {
        if (!field.mounted) return;
        final value = field.textEditingValue;
        if (selection.end > value.text.length) return;
        field.userUpdateTextEditingValue(
          value.copyWith(selection: selection),
          null,
        );
      });
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
