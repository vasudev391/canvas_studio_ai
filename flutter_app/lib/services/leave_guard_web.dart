import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'leave_guard.dart';

void Function() watchLeaving(LeaveGuard guard) {
  final ask = ((web.BeforeUnloadEvent e) {
    if (!guard.busy) return;
    e.preventDefault();
    e.returnValue = 'busy'; // older browsers; they show their own words
  }).toJS;
  web.window.addEventListener('beforeunload', ask);
  return () => web.window.removeEventListener('beforeunload', ask);
}
