import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../network/api_client.dart';
import '../network/token_store.dart';

/// Sends the app's errors to the backend, where Admin → Errors lists them.
///
/// Set once in main() in server mode. While it is null (tests, local mode)
/// [reportError] does nothing.
ErrorReporter? errorReporter;

/// Call this wherever a `catch` shows the user a message, so the team sees
/// the bug behind it too.
void reportError(Object error, StackTrace? stack, {String? context}) => errorReporter?.report(error, stack, context: context);

class ErrorReporter {
  ErrorReporter({required http.Client client, required AppConfig config, required TokenStore tokens, this.firstDelay = const Duration(seconds: 2), this.repeatDelay = const Duration(seconds: 30)})
      : _client = client,
        _config = config,
        _tokens = tokens;

  final http.Client _client;
  final AppConfig _config;
  final TokenStore _tokens;

  /// A broken layout can fail 60 times a second, so repeats are counted and
  /// sent together: soon after the first one, then at most every [repeatDelay].
  final Duration firstDelay;
  final Duration repeatDelay;

  static const _maxWaiting = 20;
  final _waiting = <String, Map<String, dynamic>>{};
  Timer? _timer;
  DateTime? _lastSent;

  /// Catches everything nothing else caught: build and layout errors, and
  /// failures in async code.
  void install() {
    final before = FlutterError.onError;
    FlutterError.onError = (details) {
      before?.call(details); // still printed in the console
      report(details.exception, details.stack, context: details.context?.toString());
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      report(error, stack);
      return false; // still printed in the console
    };
  }

  void report(Object error, StackTrace? stack, {String? context}) {
    // The server already recorded its own failures; 4xx are ordinary answers.
    if (error is ApiException && error.statusCode != null) return;
    final message = switch (error) {
      ApiException() => error.message,
      FormatException() => error.message, // its toString() quotes the text being read
      _ => error.toString(),
    };
    final kind = _kind(error);
    final key = '$kind|$message|$context';
    final known = _waiting[key];
    if (known != null) {
      known['count'] = ((known['count'] as int) + 1).clamp(1, 1000);
    } else if (_waiting.length < _maxWaiting) {
      _waiting[key] = {
        'kind': kind,
        'message': _cut(context == null ? message : '$message\n($context)', 4000),
        'stack': _cut(stack?.toString() ?? '', 20000),
        // The page, without its query: /login?from=… can hold more than a path.
        'place': kIsWeb ? _cut(Uri.base.fragment.split('?').first, 300) : defaultTargetPlatform.name,
        'count': 1,
      };
    }
    final recent = _lastSent != null && DateTime.now().difference(_lastSent!) < repeatDelay;
    _timer ??= Timer(recent ? repeatDelay : firstDelay, flush);
  }

  /// Sends what is waiting. What can't be sent waits for the next error.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    _lastSent = DateTime.now();
    final token = _tokens.token;
    for (final MapEntry(:key, value: body) in _waiting.entries.toList()) {
      try {
        final res = await _client
            .post(
              Uri.parse('${_config.apiBaseUrl}/api/errors'),
              headers: {'Content-Type': 'application/json', if (token != null) 'Authorization': 'Bearer $token'},
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 15));
        if (res.statusCode == 429 || res.statusCode >= 500) return;
        _waiting.remove(key);
      } catch (_) {
        return; // no connection: reporting must never cause errors of its own
      }
    }
  }

  static String _cut(String s, int max) => s.length <= max ? s : s.substring(0, max);

  /// Release web builds shorten class names, so the common ones are spelled out.
  static String _kind(Object e) => switch (e) {
        ApiException() => 'Connection',
        FlutterError() => 'FlutterError',
        TypeError() => 'TypeError',
        StateError() => 'StateError',
        RangeError() => 'RangeError',
        ArgumentError() => 'ArgumentError',
        NoSuchMethodError() => 'NoSuchMethodError',
        UnsupportedError() => 'UnsupportedError',
        AssertionError() => 'AssertionError',
        FormatException() => 'FormatException',
        TimeoutException() => 'TimeoutException',
        _ => e.runtimeType.toString(),
      };
}

/// Reports providers that failed (a screen that couldn't load its data).
final class ErrorObserver extends ProviderObserver {
  const ErrorObserver();

  @override
  void providerDidFail(ProviderObserverContext context, Object error, StackTrace stackTrace) => reportError(error, stackTrace, context: 'loading ${context.provider.name ?? context.provider.runtimeType}');
}
