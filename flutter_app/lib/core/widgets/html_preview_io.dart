import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'html_preview.dart';

Widget buildHtmlPreview(BuildContext context, HtmlPreview p) =>
    (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) ? _WebViewPreview(key: ValueKey(p.html.hashCode), html: p.html) : _OpenInBrowser(html: p.html);

void printScreens(String html, Size device, String title) {}

class _WebViewPreview extends StatefulWidget {
  const _WebViewPreview({super.key, required this.html});
  final String html;
  @override
  State<_WebViewPreview> createState() => _WebViewPreviewState();
}

class _WebViewPreviewState extends State<_WebViewPreview> {
  late final WebViewController _c = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(Colors.white)
    ..loadHtmlString(widget.html);

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _c);
}

/// Windows / Linux: Flutter has no official web view there yet.
class _OpenInBrowser extends StatelessWidget {
  const _OpenInBrowser({required this.html});
  final String html;

  Future<void> _open(BuildContext context) async {
    final dir = await Directory.systemTemp.createTemp('nj_canvas_');
    final file = File('${dir.path}${Platform.pathSeparator}preview.html');
    await file.writeAsString(html);
    final ok = await launchUrl(Uri.file(file.path));
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Couldn’t open a browser. File saved at ${file.path}')));
    }
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: const Color(0xFFF4F6FA),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.open_in_browser, size: 32, color: Color(0xFF5B6478)),
              const SizedBox(height: 10),
              const Text('Live preview opens in your browser on this computer.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF172033))),
              const SizedBox(height: 6),
              Text('${(html.length / 1024).toStringAsFixed(1)} KB of HTML', style: const TextStyle(fontSize: 12, color: Color(0xFF5B6478))),
              const SizedBox(height: 14),
              FilledButton.icon(onPressed: () => _open(context), icon: const Icon(Icons.open_in_new, size: 16), label: const Text('Open in browser')),
            ]),
          ),
        ),
      );
}
