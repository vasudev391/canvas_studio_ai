import 'package:web/web.dart' as web;

import 'tab_storage.dart';

TabStorage openTabStorage() {
  try {
    final storage = web.window.sessionStorage;
    storage.getItem('nj'); // throws when the browser blocks site data
    return _SessionStorage(storage);
  } catch (_) {
    return MemoryTabStorage(); // signing in still works, a refresh signs out
  }
}

class _SessionStorage implements TabStorage {
  _SessionStorage(this._storage);
  final web.Storage _storage;
  @override
  String? read(String key) => _storage.getItem(key);
  @override
  void write(String key, String? value) => value == null ? _storage.removeItem(key) : _storage.setItem(key, value);
}
