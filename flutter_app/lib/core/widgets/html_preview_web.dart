import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../../services/file_drop_web.dart';
import '../../services/preview_bridge.dart';
import 'html_preview.dart';

Widget buildHtmlPreview(BuildContext context, HtmlPreview p) => _Page(key: ValueKey(p.html.hashCode), page: p);

const _sandbox = 'allow-scripts allow-forms allow-modals allow-popups';

/// A sandboxed iframe: scripts run, but the page can't reach the app. The two
/// only send each other messages.
class _Page extends StatefulWidget {
  const _Page({super.key, required this.page});
  final HtmlPreview page;
  @override
  State<_Page> createState() => _PageState();
}

var _pages = 0;
String _newId() => 'page${_pages++}-${DateTime.now().microsecondsSinceEpoch}';

class _PageState extends State<_Page> {
  final _id = _newId();
  web.MessagePort? _line; // to the page, once it is there
  late final JSFunction _listener = _ready.toJS;

  @override
  void initState() {
    super.initState();
    web.window.addEventListener('message', _listener);
  }

  @override
  void dispose() {
    web.window.removeEventListener('message', _listener);
    _line?.close();
    super.dispose();
  }

  @override
  void didUpdateWidget(_Page old) {
    super.didUpdateWidget(old);
    if (old.page.picking != widget.page.picking || old.page.view != widget.page.view) _tell();
  }

  void _tell() => _line?.postMessage({'picking': widget.page.picking, 'view': widget.page.view}.jsify());

  void _ready(web.MessageEvent e) {
    if (_idIn(e) != _id || e.ports.toDart.isEmpty) return;
    _line?.close();
    _line = e.ports.toDart.first..onmessage = _heard.toJS;
    _tell();
  }

  void _heard(web.MessageEvent e) {
    if (!mounted || !widget.page.picking) return;
    final m = (e.data.dartify() as Map).cast<String, Object?>();
    if (m['kind'] == 'cancelled') return widget.page.onPicked?.call(null);
    if (PickedPart.of(m) case final part?) widget.page.onPicked?.call(part);
  }

  @override
  Widget build(BuildContext context) => HtmlElementView.fromTagName(
        tagName: 'iframe',
        onElementCreated: (Object element) {
          final e = element as web.HTMLElement;
          e.setAttribute('sandbox', _sandbox);
          e.setAttribute('srcdoc', withFilesToApp(withScript(widget.page.html, previewTools(_id))));
          e.style
            ..border = 'none'
            ..width = '100%'
            ..height = '100%'
            ..backgroundColor = 'white';
        },
      );
}

/// Which page of ours sent this, if any. Never reads `e.source`: that is
/// another origin's window, and Dart can't handle one.
String? _idIn(web.MessageEvent e) {
  final data = e.data;
  if (data == null || !data.isA<JSObject>()) return null;
  final id = (data as JSObject).getProperty('njCanvasTools'.toJS);
  return id.isA<JSString>() ? (id as JSString).toDart : null;
}

web.HTMLElement? _printing;

/// In a page of its own next to the window, so the preview stays as it is.
void printScreens(String html, Size device, String title) {
  _printing?.remove();
  final e = _printing = web.document.createElement('iframe') as web.HTMLElement;
  final id = _newId();
  e.setAttribute('sandbox', _sandbox);
  e.setAttribute('aria-hidden', 'true');
  e.setAttribute('srcdoc', withScript(html, printTools(id, width: device.width.round(), height: device.height.round(), title: title)));
  e.style
    ..position = 'fixed'
    ..left = '-10000px'
    ..top = '0'
    ..border = 'none'
    ..width = '${device.width}px'
    ..height = '${device.height}px';
  late final JSFunction done;
  void heard(web.MessageEvent m) {
    if (_idIn(m) != id) return;
    web.window.removeEventListener('message', done);
    e.remove();
  }

  done = heard.toJS;
  web.window.addEventListener('message', done);
  web.document.body!.append(e);
}
