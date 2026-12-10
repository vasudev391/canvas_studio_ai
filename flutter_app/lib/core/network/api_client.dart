import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/app_config.dart';

/// A failed request, with a message that is safe to show to the user.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => statusCode == null ? message : '$message ($statusCode)';
}

/// Thin wrapper over package:http: base URL, JSON, auth header, timeouts and
/// error mapping live here so repositories stay short.
class ApiClient {
  ApiClient({required http.Client client, required AppConfig config, this.tokenProvider})
      : _client = client,
        _config = config;

  final http.Client _client;
  final AppConfig _config;

  /// Returns the SSO access token (null when signed out).
  final String? Function()? tokenProvider;

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('${_config.apiBaseUrl}$path').replace(queryParameters: query);

  Map<String, String> get _headers {
    final token = tokenProvider?.call();
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<dynamic> get(String path, {Map<String, String>? query}) =>
      _send(() => _client.get(_uri(path, query), headers: _headers));

  Future<dynamic> post(String path, {Object? body}) =>
      _send(() => _client.post(_uri(path), headers: _headers, body: jsonEncode(body ?? const {})));

  Future<dynamic> patch(String path, {Object? body}) =>
      _send(() => _client.patch(_uri(path), headers: _headers, body: jsonEncode(body ?? const {})));

  Future<dynamic> delete(String path) => _send(() => _client.delete(_uri(path), headers: _headers));

  /// Uploads a file (screenshot or SRS) as multipart/form-data.
  Future<dynamic> upload(String path, {required String field, required List<int> bytes, required String fileName, Map<String, String> fields = const {}}) {
    return _send(() async {
      final req = http.MultipartRequest('POST', _uri(path))
        ..headers.addAll({..._headers}..remove('Content-Type'))
        ..fields.addAll(fields)
        ..files.add(http.MultipartFile.fromBytes(field, bytes, filename: fileName));
      return http.Response.fromStream(await _client.send(req));
    });
  }

  Future<dynamic> _send(Future<http.Response> Function() call) async {
    final http.Response res;
    try {
      res = await call().timeout(_config.timeout);
    } on TimeoutException {
      throw const ApiException('The server took too long to answer. Try again.');
    } on http.ClientException catch (e) {
      throw ApiException('Can’t reach the Studio server: ${e.message}');
    }
    final body = res.body.isEmpty ? null : _decode(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300) return body;
    final detail = body is Map && body['detail'] != null ? body['detail'].toString() : 'Request failed';
    if (res.statusCode == 401) throw const ApiException('Your session has ended. Sign in again.', statusCode: 401);
    throw ApiException(detail, statusCode: res.statusCode);
  }

  dynamic _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return text;
    }
  }
}
