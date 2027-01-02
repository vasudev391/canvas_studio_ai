import 'package:flutter/material.dart';

import 'studio_colors.dart';

/// Builds the Material theme from the studio colours. [colors] picks another
/// palette (NJ Theme); otherwise the dark or light one.
ThemeData buildStudioTheme(Brightness brightness, {StudioColors? colors}) {
  final c = colors ?? (brightness == Brightness.dark ? StudioColors.dark : StudioColors.light);
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: kSans,
    scaffoldBackgroundColor: c.bg0,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: c.onAccent,
      secondary: c.reference,
      onSecondary: c.bg0,
      error: const Color(0xFFE5484D),
      onError: Colors.white,
      surface: c.bg1,
      onSurface: c.text,
    ),
    dividerColor: c.line,
    splashFactory: NoSplash.splashFactory,
    visualDensity: VisualDensity.compact,
    extensions: [c],
  );

  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(6),
    borderSide: BorderSide(color: c.line),
  );

  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: c.text, displayColor: c.text),
    dividerTheme: DividerThemeData(color: c.line, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: c.bg2,
      hintStyle: TextStyle(color: c.text3, fontSize: 13),
      labelStyle: TextStyle(color: c.text3, fontSize: 12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(borderSide: BorderSide(color: c.accent)),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: c.bg2, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(4)),
      textStyle: TextStyle(color: c.text, fontSize: 12),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.bg1,
      indicatorColor: c.accentTint,
      height: 64,
      labelTextStyle: WidgetStatePropertyAll(TextStyle(fontSize: 12, color: c.text2)),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : Colors.transparent),
      checkColor: WidgetStatePropertyAll(c.onAccent),
      side: BorderSide(color: c.lineStrong, width: 1.5),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.lineStrong),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStatePropertyAll(c.text),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.accent : c.lineStrong),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(c.lineStrong),
      thickness: const WidgetStatePropertyAll(6),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.bg2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: BorderSide(color: c.line)),
      textStyle: TextStyle(color: c.text, fontSize: 13),
    ),
    snackBarTheme: SnackBarThemeData(
      actionTextColor: c.accent,
      backgroundColor: c.bg2,
      contentTextStyle: TextStyle(color: c.text),
      behavior: SnackBarBehavior.floating,
    ),
  );
}
