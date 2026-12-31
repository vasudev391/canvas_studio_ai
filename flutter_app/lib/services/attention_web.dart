import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'attention.dart';

Attention openAttention() => _Browser();

class _Browser implements Attention {
  web.AudioContext? _audio;

  @override
  bool get away => web.document.hidden || !web.document.hasFocus();

  @override
  NoticePermission get permission {
    if (!web.window.isSecureContext) return NoticePermission.impossible;
    try {
      return switch (web.Notification.permission) {
        'granted' => NoticePermission.allowed,
        'denied' => NoticePermission.blocked,
        _ => NoticePermission.notAsked,
      };
    } catch (_) {
      return NoticePermission.impossible; // a browser without them
    }
  }

  @override
  Future<void> ask() async {
    try {
      await web.Notification.requestPermission().toDart;
    } catch (_) {} // refused: permission says so
  }

  @override
  void notify(String title, String body, {required void Function() onOpen}) {
    try {
      final n = web.Notification(title, web.NotificationOptions(body: body, tag: 'nj-canvas-$body'));
      n.onclick = ((web.Event _) {
        web.window.focus();
        n.close();
        onOpen();
      }).toJS;
    } catch (_) {} // Chrome on Android has none for a page; the sound and the mark are there
  }

  /// Two short soft notes, made here: no file to load.
  @override
  void ring() {
    try {
      final audio = _audio ??= web.AudioContext();
      audio.resume();
      for (final (i, hz) in const [660, 880].indexed) {
        final at = audio.currentTime + 0.02 + i * 0.16;
        final gain = audio.createGain();
        gain.gain
          ..setValueAtTime(0.0001, at)
          ..exponentialRampToValueAtTime(0.12, at + 0.02)
          ..exponentialRampToValueAtTime(0.0001, at + 0.3);
        gain.connect(audio.destination);
        final note = audio.createOscillator()..frequency.value = hz.toDouble();
        note
          ..connect(gain)
          ..start(at)
          ..stop(at + 0.32);
      }
    } catch (_) {} // no sound here
  }
}
