/// Holds the signed-in user's access token, shared by AuthRepository
/// (writes it) and ApiClient (sends it).
class TokenStore {
  String? token;
}
