import '../../core/network/api_client.dart';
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

  /// The person who was signed in before a page refresh, if any. When the
  /// server can't be reached the tokens stay, so refreshing again can work.
  Future<UserProfile?> restore() async {
    try {
      return await _source.restoreSession();
    } on ApiException catch (e) {
      if (e.statusCode == 403) _tokens.clear(); // the account was disabled
      rethrow;
    }
  }

  Future<UserProfile> signIn({required String email, required String password, required bool asAdmin}) async {
    final (user, token) = await _source.signIn(email: email, password: password, asAdmin: asAdmin);
    _tokens.token = token;
    return user;
  }

  Future<bool> signupOpen() => _source.signupOpen();

  Future<bool> firstAccountFree() => _source.firstAccountFree();

  Future<void> signUp({required String name, required String email, required String password, String department = '', String reason = ''}) =>
      _source.signUp(name: name, email: email, password: password, department: department, reason: reason);

  Future<void> changePassword(String current, String next) => _source.changePassword(current, next);

  Future<UsageSummary> myUsage() => _source.myUsage();

  /// The tokens are gone at once; telling the server can finish later or fail.
  Future<void> signOut() {
    final told = _source.signOut();
    _tokens.clear();
    return told;
  }
}
