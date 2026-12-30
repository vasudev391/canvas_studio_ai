import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/preview_bridge.dart';
import 'html_preview_stub.dart'
    if (dart.library.js_interop) 'html_preview_web.dart'
    if (dart.library.io) 'html_preview_io.dart' as impl;

/// Shows a generated HTML prototype, live and clickable:
///  * Web: a sandboxed <iframe>.
///  * Android, iOS, macOS: a WebView.
///  * Windows, Linux: no built-in web view yet, so it offers
///    "Open in browser" (writes a temp file and opens it).
class HtmlPreview extends StatelessWidget {
  const HtmlPreview({super.key, required this.html, this.view = '', this.picking = false, this.onPicked});
  final String html;

  /// 'empty', 'error' or 'loading' where the page has it; '' = the normal view.
  final String view;

  /// The next tap picks a part instead of using the page.
  final bool picking;

  /// The part, or null when the person pressed Esc.
  final ValueChanged<PickedPart?>? onPicked;

  /// Whether picking, views and printing work here: only in the browser.
  static bool live = kIsWeb;

  @override
  Widget build(BuildContext context) => impl.buildHtmlPreview(context, this);

  /// Opens the browser's print window with every screen of [html] on a page of
  /// its own. "Save as PDF" there makes one file.
  static void Function(String html, {required Size device, required String title}) printScreens = _print;
  static void _print(String html, {required Size device, required String title}) => impl.printScreens(html, device, title);
}
