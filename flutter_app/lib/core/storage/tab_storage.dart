import 'tab_storage_memory.dart' if (dart.library.js_interop) 'tab_storage_web.dart' as impl;

/// Small text values that live as long as this browser tab: they survive a
/// page refresh and are gone when the tab closes.
abstract interface class TabStorage {
  String? read(String key);

  /// null removes the value.
  void write(String key, String? value);
}

/// The browser's own tab storage on the web; memory everywhere else.
TabStorage openTabStorage() => impl.openTabStorage();

/// The same, but kept when the tab or the browser is closed.
TabStorage openDeviceStorage() => impl.openDeviceStorage();

class MemoryTabStorage implements TabStorage {
  final _values = <String, String>{};
  @override
  String? read(String key) => _values[key];
  @override
  void write(String key, String? value) => value == null ? _values.remove(key) : _values[key] = value;
}
