import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/app.dart';
import 'package:nj_ui_studio/core/config/app_config.dart';
import 'package:nj_ui_studio/core/config/dev_accounts.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/storage/tab_storage.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';
import 'package:nj_ui_studio/features/ai_model/view_model/ai_model_view_model.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/features/collab/view_model/collab_view_models.dart';
import 'package:nj_ui_studio/features/history/view_model/history_view_model.dart';
import 'package:nj_ui_studio/features/projects/view_model/projects_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';

/// A server with made-up people. The access token is the person's name.
class FakeServer {
  final log = <String>[];
  bool offline = false; // nothing answers
  bool chatsBroken = false;
  bool refuseRefresh = false;
  int seconds = 3600; // how long a sign-in lasts
  String? expired; // this access token is no longer good
  Completer<void>? holdChats; // the chat list waits for this

  http.Response _json(Object b, [int status = 200]) => http.Response(jsonEncode(b), status, headers: {'content-type': 'application/json'});

  Map<String, dynamic> _person(String n) => {'id': n, 'name': n, 'email': '$n@example.com', 'role': n == 'boss' ? 'super_admin' : 'user', 'status': 'active'};

  late final client = MockClient((r) async {
    if (offline) throw http.ClientException('offline');
    final token = (r.headers['Authorization'] ?? r.headers['authorization'] ?? '').replaceFirst('Bearer ', '');
    final who = token.split('-').first;
    final p = r.url.path;
    log.add('${r.method} $p $who');
    if (p == '/api/auth/login') {
      final n = (jsonDecode(r.body) as Map)['email'].toString().split('@').first;
      return _json({'access': n, 'refresh': 'r-$n', 'expires_in': seconds, 'user': _person(n)});
    }
    if (p == '/api/auth/logout') return http.Response('', 204);
    if (p == '/api/auth/refresh') {
      if (refuseRefresh) return _json({'detail': 'Your session has expired. Please sign in again.'}, 401);
      final n = (jsonDecode(r.body) as Map)['refresh'].toString().split('-')[1];
      return _json({'access': '$n-2', 'refresh': 'r-$n-2', 'user': _person(n)});
    }
    if (who.isEmpty || token == expired) return _json({'detail': 'Please sign in.'}, 401);
    if (p == '/api/me') return _json(_person(who));
    if (p == '/api/chats') {
      await holdChats?.future;
      if (chatsBroken) return _json({'detail': 'Broken'}, 500);
      return _json({
        'chats': [
          {'id': '$who-1', 'title': '$who private chat', 'messages': [{'sender': 'user', 'text': '$who private message'}], 'revisions': []},
        ],
      });
    }
    if (p == '/api/projects') return _json({'projects': who == 'cat' ? [{'id': 'p1', 'name': 'cat_project'}] : []});
    if (p == '/api/styles') return _json({'styles': []});
    if (p == '/api/llm/providers') return _json({'providers': [], 'active_id': null});
    return _json({});
  });
}

/// The app after a page load. Sharing [tab] is the same browser tab.
ProviderContainer open(FakeServer server, TabStorage tab) {
  final c = ProviderContainer(retry: (count, error) => null, overrides: [
    appConfigProvider.overrideWithValue(const AppConfig(apiBaseUrl: 'http://s', localMode: false)),
    httpClientProvider.overrideWithValue(server.client),
    tokenStoreProvider.overrideWithValue(TokenStore(tab)),
  ]);
  addTearDown(c.dispose);
  return c;
}

Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  late FakeServer server;
  late MemoryTabStorage tab;
  setUp(() {
    server = FakeServer();
    tab = MemoryTabStorage();
  });

  SessionState session(ProviderContainer c) => c.read(sessionViewModelProvider);
  Future<void> signIn(ProviderContainer c, String who, {bool admin = false}) =>
      c.read(sessionViewModelProvider.notifier).signIn(email: '$who@example.com', password: 'x', asAdmin: admin);
  Future<void> signOut(ProviderContainer c) => c.read(sessionViewModelProvider.notifier).signOut();
  Future<List<String>> chats(ProviderContainer c) async => [for (final x in await c.read(chatsViewModelProvider.future)) x.title];

  group('page refresh', () {
    test('stays signed in', () async {
      await signIn(open(server, tab), 'cat');
      final again = open(server, tab);
      expect(session(again).restoring, isTrue);
      await tick();
      expect(session(again).user?.name, 'cat');
      expect(await chats(again), ['cat private chat']);
    });

    test('stays signed in when the access token has run out', () async {
      await signIn(open(server, tab), 'cat');
      server.expired = 'cat';
      final again = open(server, tab);
      session(again);
      await tick();
      expect(session(again).user?.name, 'cat');
      expect(TokenStore(tab).refresh, 'r-cat-2'); // the new pair is kept too
    });

    test('a new tab is signed out', () async {
      await signIn(open(server, tab), 'cat');
      final other = open(server, MemoryTabStorage());
      session(other);
      await tick();
      expect(session(other).signedIn, isFalse);
    });

    test('after signing out stays signed out', () async {
      final c = open(server, tab);
      await signIn(c, 'cat');
      await signOut(c);
      final again = open(server, tab);
      session(again);
      await tick();
      expect(session(again).signedIn, isFalse);
    });

    test('while the server is down says so, and works once it is back', () async {
      await signIn(open(server, tab), 'cat');
      server.offline = true;
      final down = open(server, tab);
      session(down);
      await tick();
      expect(session(down).signedIn, isFalse);
      expect(session(down).error, contains('Can’t reach'));
      server.offline = false;
      final up = open(server, tab);
      session(up);
      await tick();
      expect(session(up).user?.name, 'cat');
    });

    test('a refused session asks to sign in again', () async {
      await signIn(open(server, tab), 'cat');
      server
        ..expired = 'cat'
        ..refuseRefresh = true;
      final again = open(server, tab);
      session(again);
      await tick();
      expect(session(again).signedIn, isFalse);
      expect(session(again).error, contains('Sign in again'));
      expect(TokenStore(tab).refresh, isNull);
    });
  });

  group('the next account', () {
    test('gets its own data, never the previous person’s', () async {
      final c = open(server, tab);
      await signIn(c, 'cat');
      expect(await chats(c), ['cat private chat']);
      expect(await c.read(projectsViewModelProvider.future), hasLength(1));
      c.read(activeProjectIdProvider.notifier).set('p1');
      c.read(historyViewModelProvider.notifier).setQuery('secret');
      c.read(workspaceViewModelProvider('cat-1').notifier).addAttachments([const Attachment(id: 'a', name: 'cat.png', mime: 'image/png', size: 1)]);
      await signOut(c);
      await signIn(c, 'boss', admin: true);
      expect(c.read(chatByIdProvider('cat-1')), isNull); // also while loading
      expect(c.read(projectsViewModelProvider).value ?? [], isEmpty);
      expect(await chats(c), ['boss private chat']);
      expect(c.read(activeProjectIdProvider), isNull);
      expect(c.read(historyViewModelProvider).query, isEmpty);
      expect(c.read(workspaceViewModelProvider('cat-1')).attachments, isEmpty);
    });

    test('sees nothing old when its own list fails to load', () async {
      final c = open(server, tab);
      await signIn(c, 'cat');
      await chats(c);
      await signOut(c);
      server.chatsBroken = true;
      await signIn(c, 'boss');
      await expectLater(c.read(chatsViewModelProvider.future), throwsA(anything));
      expect(c.read(chatsViewModelProvider).value ?? [], isEmpty);
    });

    test('is not reached by a late answer to the previous person', () async {
      final c = open(server, tab);
      await signIn(c, 'cat');
      final hold = server.holdChats = Completer<void>();
      final late = c.read(chatRepositoryProvider).chats();
      final refused = expectLater(late, throwsA(anything));
      await tick();
      await signOut(c);
      server.holdChats = null;
      await signIn(c, 'boss');
      hold.complete();
      await refused;
      expect(session(c).user?.name, 'boss');
      expect(await chats(c), ['boss private chat']);
    });

    test('also after a session that ended by itself', () async {
      final c = open(server, tab);
      await signIn(c, 'cat');
      await chats(c);
      server
        ..expired = 'cat'
        ..refuseRefresh = true;
      await expectLater(c.read(authRepositoryProvider).myUsage(), throwsA(anything));
      expect(session(c).signedIn, isFalse);
      await signIn(c, 'dan');
      expect(await chats(c), ['dan private chat']);
    });

    test('models and styles are loaded again', () async {
      final c = open(server, tab);
      await signIn(c, 'cat');
      await c.read(aiModelsViewModelProvider.future);
      await c.read(stylesViewModelProvider.future);
      await signOut(c);
      await signIn(c, 'dan');
      await c.read(aiModelsViewModelProvider.future);
      await c.read(stylesViewModelProvider.future);
      expect(server.log, containsAll(['GET /api/llm/providers dan', 'GET /api/styles dan']));
    });
  });

  test('signing out works while the server is down', () async {
    final c = open(server, tab);
    await signIn(c, 'cat');
    await chats(c);
    server.offline = true;
    await signOut(c);
    expect(session(c).signedIn, isFalse);
    expect(TokenStore(tab).token, isNull);
    expect(TokenStore(tab).refresh, isNull);
  });

  test('a short server outage does not sign anyone out', () async {
    final c = open(server, tab);
    await signIn(c, 'cat');
    server.expired = 'cat';
    var calls = 0;
    // The first request answers 401, then the refresh can't get through.
    final api = MockClient((r) async => calls++ == 0 ? http.Response('{"detail":"expired"}', 401) : throw http.ClientException('offline'));
    final flaky = ProviderContainer(overrides: [
      appConfigProvider.overrideWithValue(const AppConfig(apiBaseUrl: 'http://s', localMode: false)),
      httpClientProvider.overrideWithValue(api),
      tokenStoreProvider.overrideWithValue(TokenStore(tab)),
    ]);
    addTearDown(flaky.dispose);
    await expectLater(flaky.read(authRepositoryProvider).myUsage(), throwsA(anything));
    expect(TokenStore(tab).refresh, 'r-cat');
  });

  group('after the hour', () {
    testWidgets('everyone is signed out by itself, also after a page refresh', (t) async {
      server.seconds = 3600;
      final first = open(server, tab);
      await signIn(first, 'cat');
      expect(session(first).ends!.difference(DateTime.now()).inMinutes, inInclusiveRange(59, 60));

      // The page is refreshed when 1 second is left.
      tab.write('nj_canvas_ends', '${DateTime.now().add(const Duration(seconds: 1)).millisecondsSinceEpoch}');
      final c = open(server, tab);
      await t.pumpWidget(UncontrolledProviderScope(container: c, child: const StudioApp()));
      await t.pump(const Duration(milliseconds: 500));
      expect(session(c).signedIn, isTrue);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1100)));
      await t.pump(const Duration(seconds: 20));
      await t.pump(const Duration(seconds: 1));
      expect(session(c).signedIn, isFalse);
      expect(session(c).error, 'Your session has ended. Sign in again.');
      expect(TokenStore(tab).refresh, isNull);
      expect(server.log, contains('POST /api/auth/logout cat'));
      expect(c.read(routerProvider).routerDelegate.currentConfiguration.uri.path, '/login');
    });

    test('the local demo ends too', () async {
      final kv = MemoryStore();
      var now = DateTime(2026, 12, 29, 10);
      LocalAdminStore store() => LocalAdminStore(kv, seed: const DevAccounts(adminPassword: 'Test-Admin-Pass1!', userPassword: 'Test-User-Pass1!'), now: () => now);
      await store().signIn(email: 'catdeo@gmail.com', password: 'Test-User-Pass1!', asAdmin: false);
      now = now.add(const Duration(minutes: 59));
      expect(await store().currentUser(), isNotNull);
      expect(await store().sessionEnds(), DateTime(2026, 12, 29, 11));
      now = now.add(const Duration(minutes: 1));
      expect(await store().currentUser(), isNull);
    });
  });

  testWidgets('Back never opens the previous person’s chat', (t) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = open(server, tab);
    await t.pumpWidget(UncontrolledProviderScope(container: c, child: const StudioApp()));
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 200));
      }
    }

    final router = c.read(routerProvider);
    String at() => router.routerDelegate.currentConfiguration.uri.toString();
    final secret = find.textContaining('cat private');

    await settle();
    await signIn(c, 'cat');
    await settle();
    router.go('/chat/cat-1');
    await settle();
    expect(secret, findsWidgets);

    await signOut(c);
    await settle();
    expect(at(), '/login'); // no link back to cat's page
    router.go('/chat/cat-1'); // Back
    await settle();
    expect(at(), '/login');
    router.go('/login?from=%2Fchat%2Fcat-1'); // an older entry in the history
    await settle();
    expect(at(), '/login');

    await signIn(c, 'boss', admin: true);
    await settle();
    expect(at(), '/admin');
    router.go('/chat/cat-1');
    await settle();
    expect(secret, findsNothing);
    await signOut(c);
    await settle();

    await signIn(c, 'dan');
    await settle();
    expect(at(), '/new');
    expect(secret, findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('a refresh stays on the same page, and a link opens after signing in', (t) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() => signIn(open(server, tab), 'cat'));
    for (final (storage, already) in [(tab, true), (MemoryTabStorage(), false)]) {
      final c = open(server, storage);
      final router = c.read(routerProvider)..go('/chat/cat-1');
      await t.pumpWidget(UncontrolledProviderScope(key: UniqueKey(), container: c, child: const StudioApp()));
      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(milliseconds: 200));
        }
      }

      await settle();
      if (!already) {
        await signIn(c, 'cat');
        await settle();
      }
      expect(router.routerDelegate.currentConfiguration.uri.toString(), '/chat/cat-1');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    }
  });
}
