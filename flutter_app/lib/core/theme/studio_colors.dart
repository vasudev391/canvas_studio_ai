import 'package:flutter/material.dart';

/// The studio's own colours ("night drafting board").
///
/// Two accents carry meaning everywhere in the app:
///  * [reference] (blueprint blue, ◆) = something taken from the
///    reference Flutter project.
///  * [accent] (drafting vermillion, ◇) = something new, or the one
///    primary action / current selection.
@immutable
class StudioColors extends ThemeExtension<StudioColors> {
  const StudioColors({
    required this.bg0,
    required this.bg1,
    required this.bg2,
    required this.sheet,
    required this.gridLine,
    required this.line,
    required this.lineStrong,
    required this.text,
    required this.text2,
    required this.text3,
    required this.accent,
    required this.onAccent,
    required this.reference,
    required this.success,
    required this.warning,
    required this.accentTint,
  });

  final Color bg0; // title bar, activity rail
  final Color bg1; // side panels
  final Color bg2; // inputs, raised items
  final Color sheet; // preview canvas
  final Color gridLine; // canvas grid
  final Color line; // borders
  final Color lineStrong;
  final Color text;
  final Color text2;
  final Color text3;
  final Color accent;
  final Color onAccent;
  final Color reference;
  final Color success;
  final Color warning;
  final Color accentTint; // selected row background

  static const dark = StudioColors(
    bg0: Color(0xFF0E1013),
    bg1: Color(0xFF14171B),
    bg2: Color(0xFF1A1E23),
    sheet: Color(0xFF101215),
    gridLine: Color(0xFF171A1F),
    line: Color(0xFF2A3038),
    lineStrong: Color(0xFF3A4048),
    text: Color(0xFFE8E4DA),
    text2: Color(0xFFA3A9B1),
    text3: Color(0xFF9AA1AA),
    accent: Color(0xFFFF6B3D),
    onAccent: Color(0xFF14171B),
    reference: Color(0xFF6CB4E0),
    success: Color(0xFF7BC79A),
    warning: Color(0xFFE0A030),
    accentTint: Color(0xFF1F1915),
  );

  static const light = StudioColors(
    bg0: Color(0xFFE9E6DE),
    bg1: Color(0xFFF2F0EA),
    bg2: Color(0xFFFFFFFF),
    sheet: Color(0xFFF7F5F0),
    gridLine: Color(0xFFE9E6DE),
    line: Color(0xFFD6D2C8),
    lineStrong: Color(0xFFB9B4A8),
    text: Color(0xFF1C1F24),
    text2: Color(0xFF4C525B),
    text3: Color(0xFF656B74),
    accent: Color(0xFFC8461C),
    onAccent: Color(0xFFFFFFFF),
    reference: Color(0xFF1F6C9C),
    success: Color(0xFF237A4A),
    warning: Color(0xFF9A6A10),
    accentTint: Color(0xFFF6E6DE),
  );

  /// "NJ Theme": the three colours of njgroup.in, all solid (no gradients).
  ///  * [njBlue]  headings and the "Group Websites" tab on the site.
  ///  * [njRed]   the red of the NJ Group logo.
  ///  * [njWhite] the page background; #F6F6F6 is the site's grey band and
  ///    #212529 its body text.
  static const njBlue = Color(0xFF1268C0);
  static const njRed = Color(0xFFE11B22);
  static const njWhite = Color(0xFFFFFFFF);

  static const nj = StudioColors(
    bg0: Color(0xFFF6F6F6),
    bg1: njWhite,
    bg2: njWhite,
    sheet: njWhite,
    gridLine: Color(0xFFF0F0F0),
    line: Color(0xFFDEE2E6),
    lineStrong: Color(0xFFC8C8C8),
    text: Color(0xFF212529),
    text2: Color(0xFF495057),
    text3: Color(0xFF5C636A),
    accent: njBlue,
    onAccent: njWhite,
    reference: njRed,
    success: Color(0xFF237A4A),
    warning: Color(0xFF9A6A10),
    accentTint: Color(0xFFE7F0FA),
  );

  static StudioColors of(BuildContext context) =>
      Theme.of(context).extension<StudioColors>() ?? dark;

  @override
  StudioColors copyWith() => this;

  @override
  StudioColors lerp(ThemeExtension<StudioColors>? other, double t) =>
      t < 0.5 ? this : (other as StudioColors? ?? this);
}

/// Spacing scale used across the studio UI.
class Gap {
  static const double xs = 4, s = 8, m = 12, l = 16, xl = 24, xxl = 32;
}

const String kSans = 'IBM Plex Sans';
const String kMono = 'IBM Plex Mono';
const List<String> kMonoFallback = [
  'JetBrains Mono',
  'Cascadia Mono',
  'Consolas',
  'Menlo',
  'DejaVu Sans Mono',
  'monospace',
];

/// Monospace text style for annotations, file names and measurements.
TextStyle mono(BuildContext context, {double size = 12, Color? color, FontWeight? weight}) {
  final c = StudioColors.of(context);
  return TextStyle(
    fontFamily: kMono,
    fontFamilyFallback: kMonoFallback,
    fontSize: size,
    color: color ?? c.text2,
    fontWeight: weight,
    height: 1.4,
  );
}
