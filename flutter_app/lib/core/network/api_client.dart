import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import 'token_store.dart';

/// A failed request, with a message that is safe to show to the user.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => statusCode == null ? message : '$message ($statusCode)';
}

/// Over a usage limit: the model was not called. The message says how much
/// was used and to ask an admin (backend 429 / local demo store).
class LimitReached extends ApiException {
  const LimitReached(super.message) : super(statusCode: 429);
}

/// Thin wrapper over package:http: base URL, JSON, auth header, timeouts and
/// error mapping live here so repositories stay short.
class ApiClient {
  ApiClient({required http.Client client, required AppConfig config, TokenStore? tokens})
      : _client = client,
        _config = config,
        _tokens = tokens ?? TokenStore();

  final http.Client _client;
  final AppConfig _config;
  final TokenStore _tokens;

  /// Called after a refused refresh: the session is over (the app signs out).
  void Function()? onSignedOut;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('${_config.apiBaseUrl}$path').replace(queryParameters: query);

  Map<String, String> get _headers {
    final token = _tokens.token;
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<dynamic> get(String path, {Map<String, String>? query}) =>
      _send(path, () => _client.get(_uri(path, query), headers: _headers));

  /// For requests that wait for the AI model. The server has its own limit
  /// (the model's timeout), and a second screen may first wait for its turn.
  static const modelTimeout = Duration(minutes: 30);

  Future<dynamic> post(String path, {Object? body, Duration? timeout}) =>
      _send(path, () => _client.post(_uri(path), headers: _headers, body: jsonEncode(body ?? const {})), timeout: timeout);

  Future<dynamic> patch(String path, {Object? body}) =>
      _send(path, () => _client.patch(_uri(path), headers: _headers, body: jsonEncode(body ?? const {})));

  Future<dynamic> put(String path, {Object? body}) =>
      _send(path, () => _client.put(_uri(path), headers: _headers, body: jsonEncode(body ?? const {})));

  Future<dynamic> delete(String path) => _send(path, () => _client.delete(_uri(path), headers: _headers));

  /// Uploads a file (screenshot or SRS) as multipart/form-data.
  Future<dynamic> upload(String path, {required String field, required List<int> bytes, required String fileName, Map<String, String> fields = const {}}) {
    return _send(path, () async {
      final req = http.MultipartRequest('POST', _uri(path))
        ..headers.addAll({..._headers}..remove('Content-Type'))
        ..fields.addAll(fields)
        ..files.add(http.MultipartFile.fromBytes(field, bytes, filename: fileName));
      return http.Response.fromStream(await _client.send(req));
    });
  }

  /// Stops when the person who made the request has signed out meanwhile: its
  /// answer must not reach whoever signed in next.
  void _checkSession(int session) {
    if (_tokens.session != session) throw const ApiException('You signed out before this finished.', statusCode: 401);
  }

  Future<dynamic> _send(String path, Future<http.Response> Function() call, {bool retried = false, Duration? timeout}) async {
    final sentWith = _tokens.token;
    final session = _tokens.session;
    final http.Response res;
    try {
      res = await call().timeout(timeout ?? _config.timeout);
    } on TimeoutException {
      throw const ApiException('The server took too long to answer. Try again.');
    } on http.ClientException catch (e) {
      throw ApiException('Can’t reach the Studio server: ${e.message}');
    }
    if (path != '/api/auth/logout') _checkSession(session);
    final body = res.body.isEmpty ? null : _decode(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300) return body;
    final detail = body is Map && body['detail'] != null ? body['detail'].toString() : 'Request failed';
    // A 401 from /api/auth/* (wrong password…) is an answer, not an expired session.
    final authCall = path.startsWith('/api/auth/');
    if (res.statusCode == 401 && !retried && !authCall) {
      // Another request may already have refreshed while this one was out.
      final renewed = _tokens.token != null && _tokens.token != sentWith;
      final ok = renewed || (_tokens.refresh != null && await _refreshOnce());
      _checkSession(session);
      if (ok) {
        return _send(path, call, retried: true, timeout: timeout); // headers are built again with the new token
      }
    }
    if (res.statusCode == 401 && authCall) throw ApiException(detail, statusCode: 401);
    if (res.statusCode == 401) {
      if (_tokens.token != null || _tokens.refresh != null) {
        _tokens.clear();
        onSignedOut?.call();
      }
      throw ApiException(body is Map && body['detail'] != null ? detail : 'Your session has ended. Sign in again.', statusCode: 401);
    }
    if (res.statusCode == 429) throw LimitReached(detail);
    throw ApiException(detail, statusCode: res.statusCode);
  }

  Future<bool>? _refreshing;

  /// One refresh at a time: requests that expire together share it, because
  /// the refresh token rotates and works only once.
  Future<bool> _refreshOnce() => _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  /// Swaps the refresh token for a new pair (it rotates). False if refused.
  /// A server that can't be reached is an error, not the end of the session.
  Future<bool> _refresh() async {
    final session = _tokens.session;
    final http.Response res;
    try {
      res = await _client
          .post(_uri('/api/auth/refresh'), headers: const {'Content-Type': 'application/json', 'Accept': 'application/json'}, body: jsonEncode({'refresh': _tokens.refresh}))
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const ApiException('The server took too long to answer. Try again.');
    } on http.ClientException catch (e) {
      throw ApiException('Can’t reach the Studio server: ${e.message}');
    }
    if (res.statusCode >= 500) throw ApiException('The server has a problem. Try again.', statusCode: res.statusCode);
    try {
      if (res.statusCode != 200 || _tokens.session != session) return false;
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      _tokens
        ..token = body['access'] as String?
        ..refresh = body['refresh'] as String?;
      return _tokens.token != null;
    } catch (_) {
      return false;
    }
  }

  dynamic _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return text;
    }
  }
}
