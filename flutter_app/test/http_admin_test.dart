import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/core/config/app_config.dart';
import 'package:nj_ui_studio/core/network/api_client.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/http_admin_data_source.dart';
import 'package:nj_ui_studio/data/sources/http_studio_data_source.dart';

const config = AppConfig(apiBaseUrl: 'http://api', localMode: false);

http.Response json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

void main() {
  test('an expired access token is refreshed once and the request retried', () async {
    final tokens = TokenStore()
      ..token = 'old'
      ..refresh = 'r1';
    final seen = <String>[];
    final client = MockClient((req) async {
      seen.add('${req.method} ${req.url.path} ${req.headers['Authorization'] ?? ''}');
      if (req.url.path == '/api/auth/refresh') {
        expect(jsonDecode(req.body), {'refresh': 'r1'});
        return json({'access': 'new', 'refresh': 'r2', 'user': {'id': 'u1', 'email': 'a@b.c', 'name': 'A', 'role': 'user', 'status': 'active'}});
      }
      return req.headers['Authorization'] == 'Bearer new' ? json({'month_used': 1, 'month_limit': 100, 'day_used': 1, 'day_limit': 20}) : json({'detail': 'expired'}, 401);
    });
    final api = ApiClient(client: client, config: config, tokens: tokens);
    final usage = await HttpStudioDataSource(api, tokens).myUsage();
    expect(usage.monthLimit, 100);
    expect(tokens.token, 'new');
    expect(tokens.refresh, 'r2');
    expect(seen, ['GET /api/me/usage Bearer old', 'POST /api/auth/refresh ', 'GET /api/me/usage Bearer new']);
  });

  test('a refused refresh signs out', () async {
    final tokens = TokenStore()
      ..token = 'old'
      ..refresh = 'r1';
    final client = MockClient((req) async => json({'detail': 'Your session has expired. Please sign in again.'}, 401));
    final api = ApiClient(client: client, config: config, tokens: tokens);
    await expectLater(api.get('/api/me'), throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)));
    expect(tokens.token, isNull);
    expect(tokens.refresh, isNull);
  });

  test('429 becomes LimitReached with the server message', () async {
    final client = MockClient((req) async => json({'detail': "You've used 20 of 20 generations today. Ask an admin for more."}, 429));
    final api = ApiClient(client: client, config: config, tokens: TokenStore()..token = 't');
    await expectLater(
      api.post('/api/generate-ui', body: {}),
      throwsA(isA<LimitReached>().having((e) => e.message, 'message', contains('20 of 20 generations today'))),
    );
  });

  test('every person is listed, not only the first hundred', () async {
    final pages = <String?>[];
    final client = MockClient((req) async {
      pages.add(req.url.queryParameters['page']);
      final from = (int.parse(req.url.queryParameters['page'] ?? '1') - 1) * 100;
      return json({'total': 230, 'items': [for (var i = from; i < from + 100 && i < 230; i++) {'id': 'u$i', 'email': '$i@b.c', 'name': '$i', 'role': 'user', 'status': 'active'}]});
    });
    final tokens = TokenStore()..token = 't';
    final users = await HttpAdminDataSource(ApiClient(client: client, config: config, tokens: tokens)).users();
    expect({for (final u in users) u.id}.length, 230);
    expect(pages, ['1', '2', '3']);
  });

  test('admin users list parses items and sends filters', () async {
    late Uri asked;
    final client = MockClient((req) async {
      asked = req.url;
      return json({
        'items': [
          {'id': 'u2', 'name': 'Meera', 'email': 'meera@njgroup.in', 'role': 'user', 'status': 'pending', 'reason': 'Partner app', 'month_used': 0, 'month_limit': 100, 'day_used': 0, 'day_limit': 20},
        ],
        'total': 1,
      });
    });
    final admin = HttpAdminDataSource(ApiClient(client: client, config: config, tokens: TokenStore()..token = 't'));
    final users = await admin.users(status: AccountStatus.pending, query: 'mee');
    expect(asked.path, '/api/admin/users');
    expect(asked.queryParameters, {'status': 'pending', 'q': 'mee', 'size': '100', 'page': '1'});
    expect(users.single.profile.status, AccountStatus.pending);
    expect(users.single.reason, 'Partner app');
    expect(users.single.usage.monthLimit, 100);
  });

  test('status changes call the matching admin route', () async {
    final paths = <String>[];
    final client = MockClient((req) async {
      paths.add(req.url.path);
      return json({'id': 'u2', 'name': 'Meera', 'email': 'm@n.in', 'role': 'user', 'status': 'active', 'month_used': 0, 'month_limit': 100, 'day_used': 0, 'day_limit': 20});
    });
    final admin = HttpAdminDataSource(ApiClient(client: client, config: config, tokens: TokenStore()..token = 't'));
    await admin.approve('u2');
    await admin.reject('u2');
    await admin.setEnabled('u2', false);
    await admin.setEnabled('u2', true);
    expect(paths, ['/api/admin/users/u2/approve', '/api/admin/users/u2/reject', '/api/admin/users/u2/disable', '/api/admin/users/u2/enable']);
  });

  test('a wrong current password does not sign the user out', () async {
    var refreshed = 0;
    final tokens = TokenStore()
      ..token = 't'
      ..refresh = 'r';
    final client = MockClient((req) async {
      if (req.url.path == '/api/auth/refresh') refreshed++;
      return json({'detail': 'Your current password is wrong.'}, 422);
    });
    final source = HttpStudioDataSource(ApiClient(client: client, config: config, tokens: tokens), tokens);
    await expectLater(source.changePassword('nope', 'Brand-new-pass1'), throwsA(isA<ApiException>().having((e) => e.message, 'message', 'Your current password is wrong.')));
    expect(refreshed, 0);
    expect(tokens.token, 't');
  });

  test('a 401 from an auth endpoint is not treated as an expired session', () async {
    var refreshed = 0;
    final tokens = TokenStore()
      ..token = 't'
      ..refresh = 'r';
    final client = MockClient((req) async {
      if (req.url.path == '/api/auth/refresh') refreshed++;
      return json({'detail': 'Wrong email or password.'}, 401);
    });
    final api = ApiClient(client: client, config: config, tokens: tokens);
    await expectLater(api.post('/api/auth/login', body: {}), throwsA(isA<ApiException>().having((e) => e.message, 'message', 'Wrong email or password.')));
    expect(refreshed, 0);
    expect(tokens.refresh, 'r');
  });

  test('changing the password keeps the new session', () async {
    final tokens = TokenStore()
      ..token = 'old'
      ..refresh = 'r-old';
    final client = MockClient((req) async => json({
          'access': 'a-new',
          'refresh': 'r-new',
          'user': {'id': 'u1', 'email': 'a@b.c', 'name': 'A', 'role': 'user', 'status': 'active', 'must_change_password': false},
        }));
    await HttpStudioDataSource(ApiClient(client: client, config: config, tokens: tokens), tokens).changePassword('Old-pass-123!', 'Brand-new-pass1');
    expect(tokens.token, 'a-new');
    expect(tokens.refresh, 'r-new');
  });

  test('requests that expire together refresh only once', () async {
    final tokens = TokenStore()
      ..token = 'old'
      ..refresh = 'r1';
    var refreshes = 0;
    final client = MockClient((req) async {
      if (req.url.path == '/api/auth/refresh') {
        refreshes++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // Rotation: the same refresh token works only once.
        if (jsonDecode(req.body)['refresh'] != 'r1') return json({'detail': 'expired'}, 401);
        return json({'access': 'new', 'refresh': 'r2', 'user': {'id': 'u1'}});
      }
      return req.headers['Authorization'] == 'Bearer new' ? json({'ok': true}) : json({'detail': 'expired'}, 401);
    });
    final api = ApiClient(client: client, config: config, tokens: tokens);
    final results = await Future.wait([api.get('/api/chats'), api.get('/api/me/usage'), api.get('/api/llm/providers')]);
    expect(results, everyElement({'ok': true}));
    expect(refreshes, 1);
    expect(tokens.token, 'new');
  });
}
