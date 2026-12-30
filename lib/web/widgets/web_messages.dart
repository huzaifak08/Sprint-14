import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/web/dashboard/web_panel.dart';

/// Above content whose latest refresh failed.
class WebRefreshFailed extends StatelessWidget {
  final DateTime loadedAt;
  final VoidCallback onRetry;
  const WebRefreshFailed({
    super.key,
    required this.loadedAt,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return WebPanel(
      padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: 18, color: Colors.amber.shade400),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              "Couldn't refresh. This is from "
              '${loadedAtText(loadedAt, DateTime.now())}.',
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}

/// "3:45 PM", with the date when it's not from today: the Windows app shows
/// what it has after days without internet.
String loadedAtText(DateTime loadedAt, DateTime now) => DateFormat(
  DateUtils.isSameDay(loadedAt, now) ? 'h:mm a' : 'd MMM y, h:mm a',
).format(loadedAt);

/// A spinner; offers [onRetry] when it takes unusually long.
class WebLoading extends StatefulWidget {
  final VoidCallback? onRetry;
  const WebLoading({super.key, this.onRetry});

  @override
  State<WebLoading> createState() => _WebLoadingState();
}

class _WebLoadingState extends State<WebLoading> {
  Timer? _timer;
  bool _long = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(
      const Duration(seconds: 20),
      () => setState(() => _long = true),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onRetry = widget.onRetry;
    if (!_long || onRetry == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return WebMessage(
      title: 'Still loading…',
      text: 'This is taking longer than usual.',
      onRetry: onRetry,
    );
  }
}

/// A centred message with one button.
class WebMessage extends StatelessWidget {
  final String title;
  final String text;
  final String retryLabel;
  final VoidCallback onRetry;
  const WebMessage({
    super.key,
    required this.title,
    required this.text,
    required this.onRetry,
    this.retryLabel = 'Try again',
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.hintColor),
              ),
              const SizedBox(height: 20),
              FilledButton(onPressed: onRetry, child: Text(retryLabel)),
            ],
          ),
        ),
      ),
    );
  }
}
