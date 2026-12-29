import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../../services/file_drop_web.dart';

/// A sandboxed iframe: scripts run, but the page can't reach the app.
Widget buildHtmlPreview(BuildContext context, String html) => HtmlElementView.fromTagName(
      key: ValueKey(html.hashCode),
      tagName: 'iframe',
      onElementCreated: (Object element) {
        final e = element as web.HTMLElement;
        e.setAttribute('sandbox', 'allow-scripts allow-forms allow-modals allow-popups');
        e.setAttribute('srcdoc', withFilesToApp(html));
        e.style
          ..border = 'none'
          ..width = '100%'
          ..height = '100%'
          ..backgroundColor = 'white';
      },
    );
