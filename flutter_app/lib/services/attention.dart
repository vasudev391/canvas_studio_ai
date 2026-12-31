import 'attention_stub.dart' if (dart.library.js_interop) 'attention_web.dart' as impl;

enum NoticePermission { impossible, notAsked, allowed, blocked }

/// Reaches the person outside the app: a notification of the browser, a sound.
abstract interface class Attention {
  /// Another tab or program is in front.
  bool get away;

  /// impossible: this browser or this address (plain http) has none.
  NoticePermission get permission;
  Future<void> ask();
  void notify(String title, String body, {required void Function() onOpen});
  void ring();
}

/// Does nothing outside the browser.
Attention openAttention() => impl.openAttention();
