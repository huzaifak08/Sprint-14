import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';

/// Chip colors from the app theme: selected chips use the primary color
/// (blue in light mode, gold in dark mode) instead of Material's default
/// secondary-container tint.
ChipThemeData themedChips(ThemeData theme) {
  final cs = theme.colorScheme;
  bool sel(Set<WidgetState> s) => s.contains(WidgetState.selected);
  return theme.chipTheme.copyWith(
    color: WidgetStateProperty.resolveWith((s) => sel(s) ? cs.primary : null),
    selectedColor: cs.primary,
    checkmarkColor: cs.onPrimary,
    labelStyle: TextStyle(
      color: WidgetStateColor.resolveWith(
        (s) => sel(s) ? cs.onPrimary : cs.onSurface,
      ),
    ),
    secondaryLabelStyle: TextStyle(color: cs.onPrimary),
  );
}

/// Segmented buttons styled like the Home toggle (primary when selected).
ButtonStyle themedSegments(ThemeData theme, {bool compact = false}) {
  final cs = theme.colorScheme;
  return SegmentedButton.styleFrom(
    selectedBackgroundColor: cs.primary,
    selectedForegroundColor: cs.onPrimary,
    side: BorderSide(color: cs.primary),
    visualDensity: compact ? VisualDensity.compact : null,
    tapTargetSize: compact ? MaterialTapTargetSize.shrinkWrap : null,
  );
}

/// Green used for money coming in / being owed, readable in both themes.
Color positiveMoneyColor(ThemeData theme) => isGlass(theme)
    ? glassPositive
    : theme.brightness == Brightness.light
    ? const Color(0xFF2E9E5B)
    : const Color(0xFF4ADE80);

/// Red used for money going out / owed, readable in both themes.
Color negativeMoneyColor(ThemeData theme) => isGlass(theme)
    ? glassNegative
    : theme.brightness == Brightness.light
    ? const Color(0xFFE5484D)
    : const Color(0xFFFF6B6B);

/// Background for bottom sheets and dialogs. In the glass theme the surface
/// is see-through, so sheets use its frosted sheet colour instead.
Color sheetColor(ThemeData theme) =>
    theme.extension<GlassStyle>()?.sheet ?? theme.colorScheme.surface;

/// Background for a pinned app bar that would otherwise use [normal]. In the
/// glass theme the bar is clear and frosts when content scrolls under it.
Color barColor(ThemeData theme, Color normal) =>
    theme.extension<GlassStyle>()?.bar ?? normal;

/// Fill for a custom sheet that paints its own background (opened with a
/// clear `backgroundColor`). In the glass theme the frosted frame from
/// `showAppSheet` paints the glass, so the fill is clear.
Color sheetFill(ThemeData theme) =>
    isGlass(theme) ? Colors.transparent : theme.colorScheme.surface;
