import 'dart:async';

import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi_windows/updates/updates.dart';

/// Looks for a new version when pressed. Turns blue once there is one, and
/// then offers to install it.
class UpdateButton extends StatefulWidget {
  final Updates updates;
  const UpdateButton(this.updates, {super.key});

  @override
  State<UpdateButton> createState() => _UpdateButtonState();
}

class _UpdateButtonState extends State<UpdateButton> {
  Updates get _updates => widget.updates;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _updates.addListener(_onChange);
    _askIfNeeded(); // it may have been found before this page opened
  }

  @override
  void dispose() {
    _updates.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    setState(() {});
    _askIfNeeded();
  }

  void _askIfNeeded() {
    if (!_updates.shouldAsk) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_updates.shouldAsk) return;
      _updates.shouldAsk = false;
      _offer();
    });
  }

  void _offer() => unawaited(
    showAppDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UpdateDialog(_updates),
    ),
  );

  Future<void> _check() async {
    setState(() => _checking = true);
    final result = await _updates.check();
    if (!mounted) return;
    setState(() => _checking = false);
    switch (result) {
      case UpdateCheck.found:
        _offer();
      case UpdateCheck.upToDate:
        AppToast.success('You have the newest version (${_updates.current})');
      case UpdateCheck.failed:
        AppToast.error("Couldn't check for updates. Check your internet.");
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_updates.possible) return const SizedBox.shrink();
    final newest = _updates.newest;
    return SizedBox.square(
      dimension: 40,
      child: _checking
          ? const Center(
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : newest == null
          ? IconButton(
              tooltip: 'Check for updates',
              onPressed: _check,
              icon: const Icon(Icons.update_rounded),
            )
          : IconButton.filled(
              tooltip: 'Update to $newest',
              onPressed: _offer,
              icon: const Icon(Icons.download_rounded, size: 20),
            ),
    );
  }
}

/// Asks whether to update now, and stays open during the download.
class _UpdateDialog extends StatelessWidget {
  final Updates updates;
  const _UpdateDialog(this.updates);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      // Then nothing may close the app any more.
      onPopInvokedWithResult: (popped, _) {
        if (popped) scheduleMicrotask(updates.cancel);
      },
      child: ListenableBuilder(
        listenable: updates,
        builder: (context, _) => AlertDialog(
          title: const Text('A new version is available'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Update from ${updates.current} to ${updates.newest}? '
                  '$appName downloads it, closes, updates and opens again. '
                  'Everything you saved stays.',
                ),
                if (updates.installing) ...[
                  const SizedBox(height: 18),
                  LinearProgressIndicator(value: updates.percent / 100),
                  const SizedBox(height: 8),
                  Text('Downloading… ${updates.percent}%'),
                ],
                if (updates.failed) ...[
                  const SizedBox(height: 14),
                  Text(
                    "Couldn't download it. Check your internet and try again.",
                    style: TextStyle(color: colors.error),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Later'),
            ),
            FilledButton(
              onPressed: updates.installing ? null : updates.install,
              child: const Text('Update now'),
            ),
          ],
        ),
      ),
    );
  }
}
