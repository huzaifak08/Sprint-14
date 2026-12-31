import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:digital_munshi/helpers/app_platform.dart';

/// The premium "Glass" theme, in the style of Apple's dark glass: panes of
/// frosted glass floating over a near-black backdrop lit by slowly drifting
/// coloured light, with a faint film grain.
///
/// Screens keep using the normal colour scheme. Its `surface` is a faint,
/// see-through white, so plain panels already read as glass. Panels that
/// use [glassPanel] / [GlassPane] also get the lit top edge, sheen, hairline
/// border and deep shadow. Things that sit on top of other content (bottom
/// sheets, dialogs, menus, toasts, pinned app bars) use the near-opaque
/// graphite [GlassStyle.sheet], so what's under them doesn't show through.

// Apple dark palette.
const _bg = Color(0xFF05060A);
const _text = Color(0xFFF5F5F7);
const _muted = Color(0xA3EBEBF5); // 64 %
const _faint = Color(0x6BEBEBF5); // 42 %
const _blue = Color(0xFF0A84FF);
const _blueHover = Color(0xFF409CFF);
const _purple = Color(0xFFBF5AF2);
const _pink = Color(0xFFFF375F);
const _teal = Color(0xFF64D2FF);
const _green = Color(0xFF30D158);
const _red = Color(0xFFFF453A);
const _orange = Color(0xFFFF9F0A);

/// Graphite glass used where there's no blur behind (sheets, dialogs).
const _sheet = Color(0xF21C1C22);

/// Pinned app bars, over a real blur.
const _bar = Color(0xB316161C);

/// Dialogs and pickers: translucent, over a full-screen blur.
const _dialog = Color(0xD11C1C22);
const _barrier = Color(0x73000000);

/// The accent gradient (blue → purple → pink) used for highlights.
const glassAccentGradient = LinearGradient(
  colors: [_teal, _blue, _purple, _pink],
  stops: [0, 0.3, 0.7, 1],
);

Color _white(double alpha) => Colors.white.withValues(alpha: alpha);

/// Extra colours only the glass theme has; absent in the other themes, so
/// `theme.extension<GlassStyle>() != null` means "glass is on".
@immutable
class GlassStyle extends ThemeExtension<GlassStyle> {
  /// Background for sheets, dialogs, menus and toasts.
  final Color sheet;

  const GlassStyle({required this.sheet});

  /// App bar background: clear, graphite once content scrolls under it.
  WidgetStateColor get bar => glassBarColor;

  @override
  GlassStyle copyWith({Color? sheet}) => GlassStyle(sheet: sheet ?? this.sheet);

  @override
  GlassStyle lerp(GlassStyle? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// Whether the glass is alive: drifting light and real blur. Not in the
/// Windows app: every frame would blur most of a big window again, which made
/// scrolling and hovering slow. There the light stands still and the glass is
/// only tinted.
abstract final class GlassEffects {
  static bool get live => liveForTest ?? (kIsWeb || isPhoneApp);

  @visibleForTesting
  static bool? liveForTest;
}

bool isGlass(ThemeData theme) => theme.extension<GlassStyle>() != null;

/// Clear until content scrolls under the bar, then graphite glass.
final WidgetStateColor glassBarColor = WidgetStateColor.resolveWith(
  (states) => states.contains(WidgetState.scrolledUnder)
      ? (GlassEffects.live ? _bar : _sheet)
      : Colors.transparent,
);

// =========================================================================
// BLUR
// =========================================================================

/// Frosted-glass filter: blur, then deepen the colours (CSS
/// `blur(..) saturate(180%)`).
ui.ImageFilter glassBlurFilter([double sigma = 30]) => ui.ImageFilter.compose(
  outer: const ColorFilter.matrix(_saturate180),
  inner: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
);

const _saturate180 = <double>[
  1.62992, -0.57216, -0.05776, 0, 0, //
  -0.17008, 1.22784, -0.05776, 0, 0, //
  -0.17008, -0.57216, 1.74224, 0, 0, //
  0, 0, 0, 1, 0, //
];

/// Real frosted glass behind [child]: what's behind is blurred (clipped to
/// [borderRadius]) under a translucent graphite [tint] with a hairline rim.
/// Just [child] outside the glass theme.
class GlassBlur extends StatelessWidget {
  final BorderRadius borderRadius;
  final Color tint;

  /// Has more behind it than the backdrop, such as a list scrolling by. Where
  /// nothing is blurred, that mustn't show through.
  final bool overContent;
  final Widget child;

  const GlassBlur({
    super.key,
    required this.borderRadius,
    required this.child,
    this.tint = const Color(0xB81C1C22),
    this.overContent = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!isGlass(Theme.of(context))) return child;
    final live = GlassEffects.live;
    final pane = DecoratedBox(
      decoration: BoxDecoration(
        color: live || !overContent ? tint : tint.withValues(alpha: 0.95),
        borderRadius: borderRadius,
        border: Border.all(color: _white(0.14)),
      ),
      child: child,
    );
    return ClipRRect(
      borderRadius: borderRadius,
      child: live
          ? BackdropFilter(filter: glassBlurFilter(24), child: pane)
          : pane,
    );
  }
}

/// [normal] outside the glass theme; clear inside it, where a [GlassBlur]
/// behind paints the glass.
Color underBlur(ThemeData theme, Color normal) =>
    isGlass(theme) ? Colors.transparent : normal;

/// `flexibleSpace` for a pinned app bar: blurs the content scrolling under
/// it in the glass theme; null (nothing) otherwise.
Widget? glassBarBlur(ThemeData theme) => isGlass(theme) && GlassEffects.live
    ? ClipRect(
        child: BackdropFilter(
          filter: glassBlurFilter(24),
          child: const SizedBox.expand(),
        ),
      )
    : null;

/// Puts a full-screen blur behind a dialog in the glass theme. Use as the
/// `builder` of `showDatePicker` / `showTimePicker`, or via `showAppDialog`.
Widget glassDialogBuilder(BuildContext context, Widget? child) {
  if (!isGlass(Theme.of(context))) return child!;
  return Stack(
    children: [
      // Unclipped, so it blurs the whole screen; fades in with the dialog.
      Positioned.fill(
        child: GlassEffects.live
            ? BackdropFilter(
                filter: glassBlurFilter(18),
                child: const SizedBox.expand(),
              )
            : const IgnorePointer(child: ColoredBox(color: Color(0x80000000))),
      ),
      child!,
    ],
  );
}

// =========================================================================
// PANES
// =========================================================================

/// [normal] in the light and dark themes; a pane of glass with the same
/// shape in the glass theme.
Decoration glassPanel(ThemeData theme, BoxDecoration normal) {
  if (!isGlass(theme)) return normal;
  return GlassDecoration(
    borderRadius: normal.borderRadius ?? BorderRadius.zero,
    circle: normal.shape == BoxShape.circle,
  );
}

/// A pane of glass: 6 % white with a sheen fading out by 40 % of the
/// height, a rim of light that is brightest along the top edge, and a deep
/// soft shadow drawn only *outside* the pane (like CSS box-shadow), so it
/// doesn't darken the see-through glass.
@immutable
class GlassDecoration extends Decoration {
  final BorderRadiusGeometry borderRadius;
  final bool circle;
  const GlassDecoration({
    this.borderRadius = BorderRadius.zero,
    this.circle = false,
  });

  RRect _shape(Rect rect, TextDirection? dir) => circle
      ? RRect.fromRectAndRadius(rect, Radius.circular(rect.shortestSide / 2))
      : borderRadius.resolve(dir).toRRect(rect);

  @override
  Path getClipPath(Rect rect, TextDirection textDirection) =>
      Path()..addRRect(_shape(rect, textDirection));

  @override
  bool hitTest(Size size, Offset position, {TextDirection? textDirection}) =>
      _shape(Offset.zero & size, textDirection).contains(position);

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _GlassPainter(this);

  @override
  bool operator ==(Object other) =>
      other is GlassDecoration &&
      other.borderRadius == borderRadius &&
      other.circle == circle;

  @override
  int get hashCode => Object.hash(borderRadius, circle);
}

class _GlassPainter extends BoxPainter {
  final GlassDecoration d;
  _GlassPainter(this.d);

  static const _fill = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x24FFFFFF), Color(0x0FFFFFFF), Color(0x0FFFFFFF)],
    stops: [0, 0.4, 1],
  );
  static const _rim = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0x4DFFFFFF), Color(0x1AFFFFFF), Color(0x12FFFFFF)],
    stops: [0, 0.35, 1],
  );

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration config) {
    final size = config.size;
    if (size == null || size.isEmpty) return;
    final rect = offset & size;
    final rrect = d._shape(rect, config.textDirection);

    if (GlassEffects.live) _paintShadow(canvas, rect, rrect);
    canvas.drawRRect(rrect, Paint()..shader = _fill.createShader(rect));
    canvas.drawRRect(
      rrect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = _rim.createShader(rect),
    );
  }

  void _paintShadow(Canvas canvas, Rect rect, RRect rrect) {
    // Shadow (CSS: 0 20px 50px -12px rgba(0,0,0,.55)), outside only.
    canvas.save();
    canvas.clipPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(rect.inflate(90)),
        Path()..addRRect(rrect),
      ),
    );
    canvas.drawRRect(
      rrect.shift(const Offset(0, 18)).deflate(12),
      Paint()
        ..color = const Color(0x8C000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 24),
    );
    canvas.restore();
  }
}

/// Colour for a `Material` panel wrapped in a [GlassPane]: clear in the
/// glass theme (the pane paints the glass), the surface otherwise.
Color panelColor(ThemeData theme) =>
    isGlass(theme) ? Colors.transparent : theme.colorScheme.surface;

/// Puts [child] on a pane of glass in the glass theme; does nothing in the
/// other themes. For `Material` panels (so ink splashes still work): give
/// the Material [panelColor] and wrap it in this.
class GlassPane extends StatelessWidget {
  final BorderRadius borderRadius;
  final Widget child;
  const GlassPane({super.key, required this.borderRadius, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!isGlass(theme)) return child;
    return DecoratedBox(
      decoration: glassPanel(theme, BoxDecoration(borderRadius: borderRadius)),
      child: child,
    );
  }
}

// =========================================================================
// BACKDROP
// =========================================================================

/// The glass backdrop: near-black, a navy glow from the top, three soft
/// orbs of light (blue, purple, teal) drifting slowly, and a faint grain.
///
/// Every backdrop reads the same clock, so pages sliding over each other
/// during a transition line up exactly.
class GlassBackground extends StatefulWidget {
  final Widget child;

  /// Drift the orbs. Off for previews.
  final bool animate;

  /// For a page's own backdrop: its route animations. The backdrop is only
  /// painted while the page moves; once it settles, the shared backdrop
  /// under the navigator shows through instead (one backdrop, not two).
  final Animation<double>? enter;
  final Animation<double>? exit;

  const GlassBackground({
    super.key,
    required this.child,
    this.animate = true,
    this.enter,
    this.exit,
  });

  @override
  State<GlassBackground> createState() => _GlassBackgroundState();
}

class _GlassBackgroundState extends State<GlassBackground>
    with WidgetsBindingObserver {
  /// Bumped to repaint the drifting orbs. Only the shared backdrop (no
  /// route animations) drives it; a page's own backdrop only paints while
  /// its route animates, and those animations repaint it.
  final _tick = ValueNotifier<int>(0);
  Timer? _timer;
  bool _wantsDrift = false;

  @override
  void initState() {
    super.initState();
    _Grain.ensure();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _wantsDrift =
        widget.animate &&
        widget.enter == null &&
        GlassEffects.live &&
        !MediaQuery.disableAnimationsOf(context);
    _syncTimer();
  }

  @override
  void didUpdateWidget(GlassBackground old) {
    super.didUpdateWidget(old);
    _wantsDrift =
        widget.animate &&
        widget.enter == null &&
        GlassEffects.live &&
        !MediaQuery.disableAnimationsOf(context);
    _syncTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncTimer();

  /// The orbs move a fraction of a pixel per frame, so ~25 updates a
  /// second is plenty; paused while the app is in the background.
  void _syncTimer() {
    final resumed =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (_wantsDrift && resumed) {
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 40),
        (_) => _tick.value++,
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _tick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            painter: _BackdropPainter(
              _tick,
              widget.enter,
              widget.exit,
              widget.animate && widget.enter == null,
              MediaQuery.devicePixelRatioOf(context),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _Orb {
  final Color color;
  final double opacity;

  /// Size and resting position, as fractions of the screen (vmax = the
  /// longer side, like CSS).
  final double size; // × vmax
  final double Function(Size s, double vmax) left;
  final double Function(Size s, double vmax) top;

  /// Where it drifts to (× width, × height), how much it grows, and how
  /// long one way takes.
  final Offset drift;
  final double scale;
  final double seconds;

  const _Orb({
    required this.color,
    required this.opacity,
    required this.size,
    required this.left,
    required this.top,
    required this.drift,
    required this.scale,
    required this.seconds,
  });
}

final _orbs = [
  _Orb(
    color: _blue,
    opacity: 0.55,
    size: 0.52,
    left: (s, v) => -0.14 * v,
    top: (s, v) => -0.18 * v,
    drift: const Offset(0.12, 0.10),
    scale: 1.10,
    seconds: 26,
  ),
  _Orb(
    color: _purple,
    opacity: 0.42,
    size: 0.46,
    left: (s, v) => s.width + 0.18 * v - 0.46 * v,
    top: (s, v) => 0.28 * s.height,
    drift: const Offset(-0.14, -0.08),
    scale: 0.92,
    seconds: 32,
  ),
  _Orb(
    color: _teal,
    opacity: 0.32,
    size: 0.38,
    left: (s, v) => 0.20 * s.width,
    top: (s, v) => s.height + 0.16 * v - 0.38 * v,
    drift: const Offset(0.10, -0.12),
    scale: 1.15,
    seconds: 38,
  ),
];

/// Whether a page backdrop with these route animations must paint. Always
/// true for the shared backdrop (no animations).
bool _isMoving(Animation<double>? enter, Animation<double>? exit) {
  if (enter == null) return true;
  final settled =
      enter.status == AnimationStatus.completed &&
      (exit == null || exit.status == AnimationStatus.dismissed);
  return !settled;
}

class _BackdropPainter extends CustomPainter {
  final Listenable clock;
  final Animation<double>? enter;
  final Animation<double>? exit;

  /// The one under the whole window, not a page's or a preview's.
  final bool shared;

  /// The screen's pixels per logical one.
  final double pixels;
  _BackdropPainter(this.clock, this.enter, this.exit, this.shared, this.pixels)
    : super(
        repaint: Listenable.merge([
          clock,
          _Grain.ready,
          _StillBackdrop.ready,
          ?enter,
          ?exit,
        ]),
      );

  @override
  void paint(Canvas canvas, Size size) {
    if (!_isMoving(enter, exit)) return;
    if (GlassEffects.live) {
      _draw(canvas, size, DateTime.now().millisecondsSinceEpoch / 1000.0);
    } else if (_StillBackdrop.of(shared ? size : null, pixels)
        case final picture?) {
      canvas.drawImageRect(
        picture,
        Offset.zero & Size(picture.width * 1.0, picture.height * 1.0),
        Offset.zero & size,
        Paint(),
      );
    } else {
      _draw(canvas, size, 0);
    }
  }

  /// [t]: seconds; everyone reads the same wall clock, so backdrops line up.
  static void _draw(Canvas canvas, Size size, double t) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = _bg);

    // Navy glow from just above the top edge.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -1.2),
          radius: 1.0,
          colors: [
            const Color(0xFF283C78).withValues(alpha: 0.35),
            const Color(0x00283C78),
          ],
          stops: const [0, 0.6],
        ).createShader(rect),
    );

    final vmax = math.max(size.width, size.height);
    for (final orb in _orbs) {
      // Ease back and forth, like CSS `ease-in-out infinite alternate`.
      final phase = (t / orb.seconds) % 2;
      final p = Curves.easeInOut.transform(phase < 1 ? phase : 2 - phase);

      final d = orb.size * vmax * (1 + (orb.scale - 1) * p);
      final center = Offset(
        orb.left(size, vmax) +
            orb.size * vmax / 2 +
            orb.drift.dx * size.width * p,
        orb.top(size, vmax) +
            orb.size * vmax / 2 +
            orb.drift.dy * size.height * p,
      );
      // A wide, soft falloff stands in for the CSS blur(90px).
      final r = d * 0.62;
      final c = orb.color.withValues(alpha: orb.opacity);
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [
              c,
              c.withValues(alpha: orb.opacity * 0.55),
              c.withValues(alpha: orb.opacity * 0.18),
              c.withValues(alpha: 0),
            ],
            stops: const [0, 0.35, 0.65, 1],
          ).createShader(Rect.fromCircle(center: center, radius: r)),
      );
    }

    final grain = _Grain.image;
    if (grain != null) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ImageShader(
            grain,
            TileMode.repeated,
            TileMode.repeated,
            Matrix4.identity().storage,
          )
          ..color = Colors.white.withValues(alpha: 0.06)
          ..blendMode = BlendMode.overlay,
      );
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      old.clock != clock ||
      old.enter != enter ||
      old.exit != exit ||
      old.pixels != pixels;
}

/// The backdrop as one picture, drawn once per window size: gradients over a
/// whole window are too slow to draw for every frame.
class _StillBackdrop {
  static final ready = ValueNotifier<int>(0);
  static ui.Image? _picture;
  static (int, int)? _wanted;
  static bool _drawing = false;

  /// Null until the first is there; stretched while a new size is drawn.
  /// Without a [window] size, the one that is there.
  static ui.Image? of(Size? window, double pixels) {
    if (window == null || window.isEmpty) return _picture;
    final wanted = (
      (window.width * pixels).round(),
      (window.height * pixels).round(),
    );
    if (_Grain.image != null && wanted != _wanted) {
      _wanted = wanted;
      if (!_drawing) unawaited(_draw());
    }
    return _picture;
  }

  static Future<void> _draw() async {
    _drawing = true;
    try {
      (int, int)? done;
      // The window may have been resized meanwhile.
      while (done != _wanted) {
        done = _wanted!;
        final (width, height) = done;
        final recorder = ui.PictureRecorder();
        _BackdropPainter._draw(
          Canvas(recorder),
          Size(width.toDouble(), height.toDouble()),
          0,
        );
        final drawing = recorder.endRecording();
        final picture = await drawing.toImage(width, height);
        drawing.dispose();
        _picture?.dispose();
        _picture = picture;
        ready.value++;
      }
    } finally {
      _drawing = false;
    }
  }
}

/// A small tile of random grey noise, made once and tiled.
class _Grain {
  static ui.Image? image;
  static final ready = ValueNotifier<bool>(false);
  static bool _started = false;

  static void ensure() {
    if (_started) return;
    _started = true;
    const n = 128;
    final rnd = math.Random(7);
    final px = Uint8List(n * n * 4);
    for (var i = 0; i < n * n; i++) {
      final v = rnd.nextInt(256);
      px[i * 4] = v;
      px[i * 4 + 1] = v;
      px[i * 4 + 2] = v;
      px[i * 4 + 3] = 255;
    }
    ui.decodeImageFromPixels(px, n, n, ui.PixelFormat.rgba8888, (img) {
      image = img;
      ready.value = true;
    });
  }
}

/// Gives each page its own backdrop, so pages sliding over each other
/// during a transition don't show through one another.
class _GlassPageTransitions extends PageTransitionsBuilder {
  final PageTransitionsBuilder inner;
  const _GlassPageTransitions(this.inner);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => inner.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    GlassBackground(enter: animation, exit: secondaryAnimation, child: child),
  );
}

// =========================================================================
// THEME
// =========================================================================

final ThemeData glassTheme = () {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: _blue,
    onPrimary: Colors.white,
    primaryContainer: Color(0xFF0B3A6E),
    onPrimaryContainer: Color(0xFFD6E8FF),
    secondary: _teal,
    onSecondary: Colors.white,
    secondaryContainer: Color(0xFF1F2A3A),
    onSecondaryContainer: _text,
    tertiary: _orange,
    onTertiary: Colors.black,
    tertiaryContainer: Color(0xFF4A3410),
    onTertiaryContainer: Color(0xFFFFE2B8),
    error: _red,
    onError: Colors.white,
    errorContainer: Color(0xFF5A1A17),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: Color(0x0FFFFFFF), // 6 % — glass
    onSurface: _text,
    onSurfaceVariant: _muted,
    surfaceContainerLowest: Color(0x08FFFFFF),
    surfaceContainerLow: Color(0x0DFFFFFF),
    surfaceContainer: Color(0x12FFFFFF),
    surfaceContainerHigh: Color(0x1AFFFFFF),
    surfaceContainerHighest: Color(0x24FFFFFF),
    outline: Color(0x38FFFFFF), // 22 %
    outlineVariant: Color(0x1FFFFFFF), // 12 %
    inverseSurface: _text,
    onInverseSurface: _bg,
    inversePrimary: Color(0xFF0060DF),
    shadow: Colors.black,
    scrim: Colors.black,
    surfaceTint: Colors.transparent,
  );

  final base = ThemeData(brightness: Brightness.dark, useMaterial3: true);
  // Apple-style type: tight tracking on large text.
  final text = base.textTheme
      .apply(bodyColor: _text, displayColor: _text)
      .copyWith(
        displayLarge: base.textTheme.displayLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -1.5,
          color: _text,
        ),
        displayMedium: base.textTheme.displayMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -1.2,
          color: _text,
        ),
        displaySmall: base.textTheme.displaySmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.9,
          color: _text,
        ),
        headlineLarge: base.textTheme.headlineLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.8,
          color: _text,
        ),
        headlineMedium: base.textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.6,
          color: _text,
        ),
        headlineSmall: base.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
          color: _text,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: _text,
        ),
      );

  RoundedRectangleBorder rounded(
    double r, [
    BorderSide side = BorderSide.none,
  ]) => RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(r),
    side: side,
  );
  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: color, width: width),
      );
  final hairline = BorderSide(color: _white(0.12));

  // Primary buttons glow in their own colour, like the site's CTA.
  final glowButton = ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled)
          ? _white(0.08)
          : (s.contains(WidgetState.pressed) ? _blueHover : _blue),
    ),
    foregroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled) ? _faint : Colors.white,
    ),
    elevation: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled) ? 0 : 8,
    ),
    shadowColor: const WidgetStatePropertyAll(Color(0x990A84FF)),
    shape: WidgetStatePropertyAll(rounded(14)),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    textTheme: text,
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: _sheet,
    cardColor: scheme.surface,
    hintColor: _faint,
    dividerColor: _white(0.1),
    dividerTheme: DividerThemeData(color: _white(0.1), thickness: 0.6),
    splashColor: _white(0.06),
    highlightColor: _white(0.04),
    iconTheme: const IconThemeData(color: _text),
    extensions: const [GlassStyle(sheet: _sheet)],
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final e in const PageTransitionsTheme().builders.entries)
          e.key: _GlassPageTransitions(e.value),
      },
    ),

    appBarTheme: AppBarTheme(
      backgroundColor: glassBarColor,
      foregroundColor: _text,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: _bg,
      ),
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: rounded(20, hairline),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: _sheet,
      modalBackgroundColor: _sheet,
      surfaceTintColor: Colors.transparent,
      // Lighter than for dialogs, so the blurred screen shows through.
      modalBarrierColor: const Color(0x59000000),
      dragHandleColor: _white(0.3),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        side: hairline,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: _dialog,
      surfaceTintColor: Colors.transparent,
      barrierColor: _barrier,
      shape: rounded(28, hairline),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: _sheet,
      surfaceTintColor: Colors.transparent,
      shape: rounded(16, hairline),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: _sheet,
      contentTextStyle: const TextStyle(color: _text),
      actionTextColor: _blueHover,
      behavior: SnackBarBehavior.floating,
      shape: rounded(14, hairline),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: _sheet,
        borderRadius: BorderRadius.circular(10),
        border: Border.fromBorderSide(hairline),
      ),
      textStyle: const TextStyle(color: _text, fontSize: 12),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: _white(0.06),
      hintStyle: const TextStyle(color: _faint),
      labelStyle: const TextStyle(color: _muted),
      floatingLabelStyle: const TextStyle(color: _blueHover),
      prefixIconColor: _muted,
      suffixIconColor: _muted,
      border: field(_white(0.12)),
      enabledBorder: field(_white(0.12)),
      focusedBorder: field(_blue, 1.5),
      errorBorder: field(_red),
      focusedErrorBorder: field(_red, 1.5),
    ),
    filledButtonTheme: FilledButtonThemeData(style: glowButton),
    elevatedButtonTheme: ElevatedButtonThemeData(style: glowButton),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: _text,
        backgroundColor: _white(0.1),
        side: BorderSide(color: _white(0.12)),
        shape: rounded(14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: _blueHover),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: _blue,
      foregroundColor: Colors.white,
      elevation: 8,
      highlightElevation: 10,
      shape: rounded(18),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: _white(0.06),
      selectedColor: _blue,
      side: BorderSide(color: _white(0.12)),
      shape: const StadiumBorder(),
      labelStyle: const TextStyle(color: _text),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        side: WidgetStatePropertyAll(BorderSide(color: _white(0.12))),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? _blue : _white(0.04),
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? _green : _white(0.16),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? _blue : Colors.transparent,
      ),
      side: BorderSide(color: _white(0.35), width: 1.5),
      shape: rounded(5),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: _bar,
      indicatorColor: _white(0.14),
      surfaceTintColor: Colors.transparent,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: _text,
      unselectedLabelColor: _faint,
      indicatorColor: _blue,
      dividerColor: _white(0.08),
    ),
    listTileTheme: const ListTileThemeData(iconColor: _muted),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: _blue,
      linearTrackColor: _white(0.1),
      circularTrackColor: Colors.transparent,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: _blue,
      inactiveTrackColor: _white(0.14),
      thumbColor: Colors.white,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: _blue,
      selectionColor: _blue.withValues(alpha: 0.35),
      selectionHandleColor: _blue,
    ),

    datePickerTheme: DatePickerThemeData(
      backgroundColor: _dialog,
      surfaceTintColor: Colors.transparent,
      headerBackgroundColor: Colors.transparent,
      headerForegroundColor: _text,
      shape: rounded(28, hairline),
      dayBackgroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? _blue : null,
      ),
      dayForegroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Colors.white : _text,
      ),
      todayBorder: const BorderSide(color: _blue),
      confirmButtonStyle: TextButton.styleFrom(foregroundColor: _blueHover),
      cancelButtonStyle: TextButton.styleFrom(foregroundColor: _muted),
    ),
    timePickerTheme: TimePickerThemeData(
      backgroundColor: _dialog,
      shape: rounded(28, hairline),
      dialHandColor: _blue,
      dialTextColor: _text,
      dialBackgroundColor: _white(0.06),
      hourMinuteTextColor: _text,
      hourMinuteColor: _white(0.06),
      dayPeriodTextColor: _text,
      entryModeIconColor: _blueHover,
    ),
  );
}();

/// Green / red for money in the glass theme (Apple system colours).
const glassPositive = _green;
const glassNegative = _red;
