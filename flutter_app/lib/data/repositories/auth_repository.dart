import '../../core/network/token_store.dart';
import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// Signs the user in and keeps the access token for the API client.
class AuthRepository {
  AuthRepository(this._source, this._tokens);
  final StudioDataSource _source;
  final TokenStore _tokens;

  bool get isLocal => _source.isLocal;
  String? get token => _tokens.token;

  Future<UserProfile?> restore() => _source.restoreSession();

  Future<UserProfile> signIn({String? name, String? email}) async {
    final (user, token) = await _source.signIn(name: name, email: email);
    _tokens.token = token;
    return user;
  }

  Future<void> signOut() async {
    try {
      await _source.signOut();
    } finally {
      _tokens.token = null;
    }
  }
}
