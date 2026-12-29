import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/app.dart';
import 'package:nj_ui_studio/core/config/app_config.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/storage/tab_storage.dart';
import 'package:nj_ui_studio/core/widgets/common.dart';
import 'package:nj_ui_studio/core/widgets/html_preview.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';

/// Lists chats without their screens, like the server does when asked.
class Server {
  Server({this.count = 1});
  final int count;
  final log = <String>[];
  bool broken = false;
  final restored = <Map<String, dynamic>>[];

  Map<String, dynamic> _rev(String id, {bool html = true}) => {'id': id, 'note': 'n$id', 'created_at': '2026-01-0${id.codeUnitAt(0) - 64}T00:00:00Z', if (html) 'html': '<p>$id</p>', if (!html) 'size': 2048};
  Map<String, dynamic> _chat(int i, {bool html = true}) => {
        'id': 'c$i', 'title': 'Chat $i', 'updated_at': '2026-01-01T00:00:00Z', if (!html) 'partial': true,
        'messages': [{'sender': 'user', 'text': 'hello $i'}],
        'revisions': [_rev('A', html: html), _rev('B', html: html), ...restored],
      };

  late final client = MockClient((r) async {
    http.Response ok(Object b) => http.Response(jsonEncode(b), 200, headers: {'content-type': 'application/json'});
    final p = r.url.path;
    log.add('${r.method} $p${r.url.hasQuery ? '?${r.url.query}' : ''}');
    if (p == '/api/auth/login') return ok({'access': 'a', 'refresh': 'r', 'user': {'id': 'u', 'name': 'U', 'email': 'u@example.com', 'role': 'user', 'status': 'active'}});
    if (p == '/api/chats') return ok({'chats': [for (var i = 0; i < count; i++) _chat(i, html: false)]});
    if (p.endsWith('/restore')) {
      final from = (jsonDecode(r.body) as Map)['revision'];
      final rev = {..._rev('C'), 'note': 'Restored REV $from', 'html': '<p>$from</p>'};
      restored.add(rev);
      return ok(rev);
    }
    if (p.startsWith('/api/chats/c')) {
      if (broken) return http.Response(jsonEncode({'detail': 'Broken'}), 500);
      return ok(_chat(int.parse(p.split('/').last.substring(1))));
    }
    if (p == '/api/projects') return ok({'projects': []});
    if (p == '/api/styles') return ok({'styles': []});
    if (p == '/api/llm/providers') return ok({'providers': [], 'active_id': null});
    if (p.endsWith('/comments')) return ok({'comments': []});
    return ok({});
  });

  int asked(String path) => log.where((l) => l == 'GET $path').length;
}

Future<ProviderContainer> online(Server s) async {
  final c = ProviderContainer(retry: (count, error) => null, overrides: [
    appConfigProvider.overrideWithValue(const AppConfig(apiBaseUrl: 'http://s', localMode: false)),
    httpClientProvider.overrideWithValue(s.client),
    tokenStoreProvider.overrideWithValue(TokenStore(MemoryTabStorage())),
  ]);
  addTearDown(c.dispose);
  await c.read(sessionViewModelProvider.notifier).signIn(email: 'u@example.com', password: 'x', asAdmin: false);
  await c.read(chatsViewModelProvider.future);
  return c;
}

void main() {
  test('the list comes without screens; opening a chat brings them, once', () async {
    final s = Server();
    final c = await online(s);
    expect(s.log, contains('GET /api/chats?screens=false'));
    final chat = c.read(chatByIdProvider('c0'))!;
    expect(chat.partial, isTrue);
    expect(chat.revisions.last.diff, '2.0 KB'); // the size is known before the screen is
    final chats = c.read(chatsViewModelProvider.notifier);
    await Future.wait([chats.loadScreens('c0'), chats.loadScreens('c0')]);
    await chats.loadScreens('c0');
    expect(s.asked('/api/chats/c0'), 1);
    expect(c.read(chatByIdProvider('c0'))!.partial, isFalse);
    expect(c.read(chatByIdProvider('c0'))!.current!.html, '<p>B</p>');
  });

  test('restoring a revision is saved on the server', () async {
    final s = Server();
    final c = await online(s);
    await c.read(chatsViewModelProvider.notifier).loadScreens('c0');
    await c.read(workspaceViewModelProvider('c0').notifier).restore('A');
    expect(s.log, contains('POST /api/chats/c0/restore'));
    expect(c.read(chatByIdProvider('c0'))!.current!.html, '<p>A</p>');
    c.invalidate(chatsViewModelProvider); // a page refresh
    await c.read(chatsViewModelProvider.future);
    expect([for (final r in c.read(chatByIdProvider('c0'))!.revisions) r.id], ['A', 'B', 'C']);
  });

  group('in the app', () {
    Future<ProviderContainer> show(WidgetTester tester, Server s, String route) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = (await tester.runAsync(() => online(s)))!;
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const StudioApp()));
      c.read(routerProvider).go(route);
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      return c;
    }

    for (final route in [Routes.chat('c0'), Routes.preview('c0'), Routes.versions('c0')]) {
      testWidgets('$route shows the screen', (tester) async {
        await show(tester, Server(), route);
        expect(tester.widgetList<HtmlPreview>(find.byType(HtmlPreview)).map((p) => p.html), contains('<p>B</p>'));
      });
    }

    testWidgets('a chat that is gone says so on its revisions page', (tester) async {
      await show(tester, Server(), Routes.versions('gone'));
      expect(find.textContaining('doesn’t exist any more'), findsOneWidget);
    });

    testWidgets('a screen that can’t be loaded can be tried again', (tester) async {
      final s = Server()..broken = true;
      await show(tester, s, Routes.chat('c0'));
      expect(find.byType(HtmlPreview), findsNothing);
      expect(find.byType(ErrorPanel), findsOneWidget);
      s.broken = false;
      await tester.tap(find.descendant(of: find.byType(ErrorPanel), matching: find.byType(StudioButton)));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(HtmlPreview), findsOneWidget);
    });

    testWidgets('Prototypes shows a few live screens at a time', (tester) async {
      final s = Server(count: 40);
      await show(tester, s, Routes.prototypes);
      expect(find.byType(HtmlPreview), findsNWidgets(12));
      expect(s.log.where((l) => l.startsWith('GET /api/chats/c')).length, 12);
      await tester.ensureVisible(find.text('Show more (28 left)'));
      await tester.tap(find.text('Show more (28 left)'));
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(HtmlPreview), findsNWidgets(24));
    });
  });
}
