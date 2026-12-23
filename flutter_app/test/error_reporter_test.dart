import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/core/config/app_config.dart';
import 'package:nj_ui_studio/core/monitoring/error_reporter.dart';
import 'package:nj_ui_studio/core/network/api_client.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';

void main() {
  late List<Map<String, dynamic>> sent;
  late int answer;
  late ErrorReporter reporter;

  setUp(() {
    sent = [];
    answer = 204;
    reporter = ErrorReporter(
      client: MockClient((req) async {
        expect(req.url.toString(), 'http://api/api/errors');
        expect(req.headers['Authorization'], 'Bearer t');
        sent.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response('', answer);
      }),
      config: const AppConfig(apiBaseUrl: 'http://api', localMode: false),
      tokens: TokenStore()..token = 't',
    );
  });

  test('repeats are sent once, with a count', () async {
    for (var i = 0; i < 60; i++) {
      reporter.report(StateError('bad'), StackTrace.current);
    }
    await reporter.flush();
    expect(sent.single['count'], 60);
    expect(sent.single['kind'], 'StateError');
    await reporter.flush();
    expect(sent, hasLength(1));
  });

  test('answers from the server are not reported, lost connections are', () async {
    reporter
      ..report(const ApiException('Wrong email or password.', statusCode: 401), null)
      ..report(const LimitReached('Used up'), null)
      ..report(const ApiException('Can’t reach the Studio server'), null);
    await reporter.flush();
    expect(sent.single['kind'], 'Connection');
  });

  test('what could not be sent is kept for the next try', () async {
    answer = 503;
    reporter.report(StateError('bad'), null);
    await reporter.flush();
    answer = 204;
    await reporter.flush();
    expect(sent, hasLength(2));
    await reporter.flush();
    expect(sent, hasLength(2));
  });

  test('text being parsed is left out', () async {
    reporter.report(const FormatException('Unexpected character', 'my private prompt', 3), null);
    await reporter.flush();
    expect(jsonEncode(sent.single), isNot(contains('private')));
  });
}
