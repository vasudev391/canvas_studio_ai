import 'leave_guard_stub.dart' if (dart.library.js_interop) 'leave_guard_web.dart' as impl;

/// While the AI works, the browser asks before it closes or reloads the page.
class LeaveGuard {
  final _working = <String>{};
  bool get busy => _working.isNotEmpty;

  void set(String chatId, bool working) => working ? _working.add(chatId) : _working.remove(chatId);
}

/// Makes the browser ask. Returns how to stop. Does nothing outside the browser.
void Function() watchLeaving(LeaveGuard guard) => impl.watchLeaving(guard);
