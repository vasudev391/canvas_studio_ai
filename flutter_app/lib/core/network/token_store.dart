import '../storage/tab_storage.dart';

/// Holds the signed-in user's tokens, shared by AuthRepository / the data
/// source (write them) and ApiClient (sends the access token, refreshes it).
/// Kept with the browser tab: a page refresh stays signed in, closing the tab
/// signs out.
class TokenStore {
  TokenStore([TabStorage? storage]) : _storage = storage ?? MemoryTabStorage();
  final TabStorage _storage;

  static const _access = 'nj_canvas_access';
  static const _refresh = 'nj_canvas_refresh';
  static const _ends = 'nj_canvas_ends';

  late String? _tokenValue = _storage.read(_access);
  late String? _refreshValue = _storage.read(_refresh);

  /// Short-lived access token (15 min).
  String? get token => _tokenValue;
  set token(String? value) => _storage.write(_access, _tokenValue = value);

  /// Refresh token (until the sign-in ends), rotated on every refresh.
  String? get refresh => _refreshValue;
  set refresh(String? value) => _storage.write(_refresh, _refreshValue = value);

  /// When this sign-in ends. Refreshing the tokens never moves it.
  DateTime? get ends => _endsValue;
  late DateTime? _endsValue = switch (int.tryParse(_storage.read(_ends) ?? '')) {
    final ms? => DateTime.fromMillisecondsSinceEpoch(ms),
    null => null,
  };
  void endsIn(int? seconds) {
    _endsValue = seconds == null ? null : DateTime.now().add(Duration(seconds: seconds));
    _storage.write(_ends, _endsValue?.millisecondsSinceEpoch.toString());
  }

  /// Goes up each time somebody leaves, so an answer to the previous person's
  /// request can be recognised and dropped.
  int get session => _session;
  int _session = 0;

  void clear() {
    token = null;
    refresh = null;
    endsIn(null);
    _session++;
  }
}
