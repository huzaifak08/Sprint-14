import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_sheet.dart';

/// Opens [child] in a panel on the right (the whole page on a phone).
/// `Navigator.pop` closes it, so the phone's screens work in it as they are.
///
/// Give a [title] when [child] has no bar of its own. A [form] doesn't close
/// on a click beside it, which would lose what was typed.
Future<T?> showWebPanel<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  String? title,
  bool form = false,
  double width = 500,
}) {
  return Navigator.of(context, rootNavigator: true).push(
    RawDialogRoute<T>(
      barrierDismissible: !form,
      barrierLabel: 'Close',
      barrierColor: const Color(0x99000000),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => Align(
        alignment: Alignment.centerRight,
        child: _Panel(title: title, width: width, child: builder(context)),
      ),
      transitionBuilder: (context, animation, _, child) => SlideTransition(
        position: animation.drive(
          Tween(
            begin: const Offset(0.25, 0),
            end: Offset.zero,
          ).chain(CurveTween(curve: Curves.easeOutCubic)),
        ),
        child: FadeTransition(opacity: animation, child: child),
      ),
    ),
  );
}

class _Panel extends StatelessWidget {
  final String? title;
  final double width;
  final Widget child;
  const _Panel({required this.title, required this.width, required this.child});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // Nearly the whole window: take all of it.
    final full = media.size.width < width + 80;
    final size = Size(full ? media.size.width : width, media.size.height);
    final title = this.title;
    return SizedBox.fromSize(
      size: size,
      child: Material(
        color: const Color(0xFF17171C),
        shape: full
            ? null
            : const Border(left: BorderSide(color: Color(0x24FFFFFF))),
        child: MediaQuery(
          // The screens inside lay themselves out for the panel's width.
          data: media.copyWith(size: size),
          child: title == null
              ? child
              : SafeArea(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 14, 12, 0),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Close',
                              onPressed: () => Navigator.maybePop(context),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                      ),
                      Expanded(child: SingleChildScrollView(child: child)),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// Asks before [action]. [destructive]: it can't be taken back.
Future<bool> confirmWeb(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  bool destructive = true,
}) async {
  final ok = await showAppDialog<bool>(
    context: context,
    builder: (context) {
      final colors = Theme.of(context).colorScheme;
      return AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Text(text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: colors.error,
                    foregroundColor: colors.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      );
    },
  );
  return ok ?? false;
}
