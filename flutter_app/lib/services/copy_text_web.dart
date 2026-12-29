import 'dart:js_interop';

import 'package:flutter/services.dart';
import 'package:web/web.dart' as web;

Future<void> copyText(String text) async {
  if (web.window.isSecureContext) return Clipboard.setData(ClipboardData(text: text));
  final box = web.HTMLTextAreaElement()
    ..value = text
    ..readOnly = true;
  box.style
    ..position = 'fixed'
    ..opacity = '0';
  final before = web.document.activeElement;
  web.document.body!.append(box);
  box.select();
  final done = web.document.execCommand('copy');
  box.remove();
  if (before != null && before.isA<web.HTMLElement>()) (before as web.HTMLElement).focus();
  if (!done) throw PlatformException(code: 'copy_fail', message: 'The browser refused to copy.');
}
