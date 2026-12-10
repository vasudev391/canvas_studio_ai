import '../../core/network/token_store.dart';
import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// Signs the user in and keeps the access token for the API client.
class AuthRepository {
  AuthRepository(this._source, this._tokens);
  final StudioDataSource _source;
  final TokenStore _tokens;

  String? get token => _tokens.token;

  Future<UserProfile> signIn() async {
    final (user, token) = await _source.signIn();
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
