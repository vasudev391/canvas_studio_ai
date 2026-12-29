import 'package:web/web.dart' as web;

import 'tab_storage.dart';

TabStorage openTabStorage() => _open(() => web.window.sessionStorage);
TabStorage openDeviceStorage() => _open(() => web.window.localStorage);

TabStorage _open(web.Storage Function() find) {
  try {
    final storage = find()..getItem('nj'); // throws when the browser blocks site data
    return _BrowserStorage(storage);
  } catch (_) {
    return MemoryTabStorage(); // the app still works, but a refresh signs out
  }
}

class _BrowserStorage implements TabStorage {
  _BrowserStorage(this._storage);
  final web.Storage _storage;
  @override
  String? read(String key) => _storage.getItem(key);
  @override
  void write(String key, String? value) => value == null ? _storage.removeItem(key) : _storage.setItem(key, value);
}
