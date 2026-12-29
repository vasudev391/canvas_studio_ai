import 'copy_text_stub.dart' if (dart.library.js_interop) 'copy_text_web.dart' as impl;

/// Copies [text]. Also where the browser refuses the normal way: at the plain
/// http address that colleagues open on the office network.
Future<void> copyText(String text) => impl.copyText(text);
