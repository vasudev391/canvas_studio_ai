/// Holds the signed-in user's tokens, shared by AuthRepository / the data
/// source (write them) and ApiClient (sends the access token, refreshes it).
/// Kept in memory only: closing the app signs out in server mode.
class TokenStore {
  String? token; // short-lived access token (15 min)
  String? refresh; // refresh token (7 days), rotated on every refresh
}
