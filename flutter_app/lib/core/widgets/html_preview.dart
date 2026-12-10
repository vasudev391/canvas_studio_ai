import 'package:flutter/material.dart';

import 'html_preview_stub.dart'
    if (dart.library.js_interop) 'html_preview_web.dart'
    if (dart.library.io) 'html_preview_io.dart' as impl;

/// Shows a generated HTML prototype, live and clickable:
///  * Web: a sandboxed <iframe>.
///  * Android, iOS, macOS: a WebView.
///  * Windows, Linux: no built-in web view yet, so it offers
///    "Open in browser" (writes a temp file and opens it).
class HtmlPreview extends StatelessWidget {
  const HtmlPreview({super.key, required this.html});
  final String html;

  @override
  Widget build(BuildContext context) => impl.buildHtmlPreview(context, html);
}
