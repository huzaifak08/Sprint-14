import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';

/// `showModalBottomSheet`, but in the glass theme the sheet is real frosted
/// glass: what's behind it is blurred and its colours deepened, under a
/// translucent graphite tint with a lit top rim. Same as the normal sheet in
/// the other themes.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  bool isScrollControlled = false,
  bool? showDragHandle,
  bool useSafeArea = false,
  ShapeBorder? shape,
}) {
  final theme = Theme.of(context);
  if (!isGlass(theme)) {
    return showModalBottomSheet<T>(
      context: context,
      builder: builder,
      backgroundColor: backgroundColor,
      isScrollControlled: isScrollControlled,
      showDragHandle: showDragHandle,
      useSafeArea: useSafeArea,
      shape: shape,
    );
  }

  final radius = shape is RoundedRectangleBorder
      ? shape.borderRadius.resolve(Directionality.of(context))
      : const BorderRadius.vertical(top: Radius.circular(28));
  final handle =
      showDragHandle ?? theme.bottomSheetTheme.showDragHandle ?? false;

  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    // The frame paints the glass and the handle.
    backgroundColor: Colors.transparent,
    elevation: 0,
    showDragHandle: false,
    shape: RoundedRectangleBorder(borderRadius: radius),
    clipBehavior: Clip.antiAlias,
    builder: (ctx) => GlassSheetFrame(
      borderRadius: radius,
      handle: handle,
      child: builder(ctx),
    ),
  );
}

/// Frosted glass behind a bottom sheet's content.
class GlassSheetFrame extends StatelessWidget {
  final BorderRadius borderRadius;
  final bool handle;
  final Widget child;

  const GlassSheetFrame({
    super.key,
    required this.borderRadius,
    required this.child,
    this.handle = false,
  });

  @override
  Widget build(BuildContext context) {
    final live = GlassEffects.live;
    final sheet = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: live
              ? const [Color(0xB32A2A33), Color(0xA31C1C22)]
              : const [Color(0xFA2A2A33), Color(0xFA1C1C22)],
          stops: const [0, 0.35],
        ),
        border: const Border(top: BorderSide(color: Color(0x33FFFFFF))),
      ),
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(top: handle ? 22 : 0),
            child: child,
          ),
          if (handle)
            Positioned(
              top: 10,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  width: 36,
                  height: 5,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return ClipRRect(
      borderRadius: borderRadius,
      child: live
          ? BackdropFilter(filter: glassBlurFilter(), child: sheet)
          : sheet,
    );
  }
}

/// `showDialog`, with a full-screen frosted blur behind the dialog in the
/// glass theme. Same as `showDialog` in the other themes.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  if (!isGlass(Theme.of(context))) {
    return showDialog<T>(
      context: context,
      builder: builder,
      barrierDismissible: barrierDismissible,
    );
  }
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (ctx) => glassDialogBuilder(ctx, builder(ctx)),
  );
}
