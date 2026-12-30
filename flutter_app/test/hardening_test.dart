import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/app.dart';
import 'package:nj_ui_studio/core/config/app_config.dart';
import 'package:nj_ui_studio/core/config/dev_accounts.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/network/api_client.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/storage/tab_storage.dart';
import 'package:nj_ui_studio/core/widgets/common.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/llm_probe.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';
import 'package:nj_ui_studio/data/sources/local_studio_data_source.dart';
import 'package:nj_ui_studio/features/admin/view_model/admin_view_model.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/features/collab/view_model/collab_view_models.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';
import 'package:nj_ui_studio/services/document_reader.dart';
import 'package:nj_ui_studio/services/llm_client.dart';
import 'package:nj_ui_studio/services/provider_import.dart';

/// A server with one chat. What it answers can be changed by each test.
class Server {
  Server({this.revisions = const ['A', 'B', 'C'], this.plan = false});
  List<String> revisions;
  bool plan; // a plan is waiting in the chat
  bool models = true;
  bool modelsBroken = false;
  bool refuse = false; // changing or deleting a chat
  bool mustChange = false;
  (int, Map<String, dynamic>) build = (200, {'reply': 'Which bank?', 'revision': null});
  Completer<void>? holdBuild;
  final built = <Map<String, dynamic>>[];
  int resolved = 0; // comments
  final extra = <Map<String, dynamic>>[]; // revisions made since
  Future<(int, Map<String, dynamic>)?> Function(http.Request)? first; // answers before the rest; null = the usual answer

  static Map<String, dynamic> rev(String id, String html, {String note = ''}) => {'id': id, 'note': note, 'created_at': '2026-01-01T00:00:00Z', 'html': html};

  late final client = MockClient((r) async {
    http.Response ok(Object b, [int status = 200]) => http.Response(jsonEncode(b), status, headers: {'content-type': 'application/json'});
    final p = r.url.path;
    if (await first?.call(r) case (final status, final body)?) return ok(body, status);
    if (p == '/api/auth/login') {
      final n = (jsonDecode(r.body) as Map)['email'].toString().split('@').first;
      return ok({'access': n, 'refresh': 'r', 'user': {'id': n, 'name': n, 'email': '$n@example.com', 'role': n == 'boss' ? 'super_admin' : 'user', 'status': 'active', 'must_change_password': mustChange}});
    }
    if (p == '/api/llm/providers') {
      if (modelsBroken) return ok({'detail': 'Broken list'}, 500);
      return ok({'providers': [if (models) {'id': 'm', 'name': 'Qwen', 'kind': 'vllm', 'base_url': 'http://10.0.0.5/v1', 'model': 'q'}], 'active_id': models ? 'm' : null});
    }
    if (p == '/api/chats') {
      return ok({'chats': [
        {
          'id': 'c0', 'title': 'Loan chat', 'updated_at': '2026-01-01T00:00:00Z', 'style_id': 's1', 'style_name': 'Gold',
          'messages': [
            {'sender': 'user', 'text': 'loan screen'},
            if (plan)
              {'id': 'p1', 'sender': 'ai', 'text': 'A form', 'plan': {'status': 'waiting', 'summary': 'A form', 'questions': [{'question': 'Platform?', 'options': ['Mobile', 'Web']}, {'question': 'EMI?', 'options': ['Yes', 'No']}]}},
            if (revisions.isNotEmpty) {'sender': 'ai', 'text': 'old answer', 'revision': revisions.last},
          ],
          'revisions': [for (final x in revisions) rev(x, '<p>$x</p>'), ...extra],
        },
      ]});
    }
    if (p.endsWith('/restore')) {
      final from = (jsonDecode(r.body) as Map)['revision'];
      final all = [for (final x in revisions) rev(x, '<p>$x</p>'), ...extra];
      final made = rev(String.fromCharCode(65 + all.length), all.firstWhere((x) => x['id'] == from)['html'] as String, note: 'Restored REV $from');
      extra.add(made);
      return ok(made);
    }
    if (p == '/api/generate-ui') {
      built.add(jsonDecode(r.body) as Map<String, dynamic>);
      await holdBuild?.future;
      return ok(build.$2, build.$1);
    }
    if (p == '/api/chats/c0' && r.method != 'GET' && refuse) return ok({'detail': 'Not now'}, 500);
    if (p == '/api/styles') return ok({'styles': [{'id': 's1', 'name': 'Gold', 'mine': true}]});
    if (p == '/api/projects') return ok({'projects': []});
    final comment = {'id': 'k1', 'chat_id': 'c0', 'author_id': 'cat', 'author_name': 'cat', 'body': 'Bigger', 'created_at': '2026-01-01T00:00:00Z'};
    if (p == '/api/comments/k1/resolve') {
      resolved++;
      return ok({...comment, 'resolved': true});
    }
    if (p.endsWith('/comments')) return ok({'comments': [comment]});
    if (p == '/api/admin/users') {
      final q = r.url.queryParameters['q'] ?? '';
      final all = ['asha', 'bina'].where((n) => n.contains(q));
      return ok({'total': all.length, 'items': [for (final n in all) {'id': n, 'name': n, 'email': '$n@example.com', 'role': 'user', 'status': 'active'}]});
    }
    return ok({});
  });
}

Future<ProviderContainer> online(Server s, {String who = 'cat'}) async {
  final c = ProviderContainer(retry: (count, error) => null, overrides: [
    appConfigProvider.overrideWithValue(const AppConfig(apiBaseUrl: 'http://s', localMode: false)),
    httpClientProvider.overrideWithValue(s.client),
    tokenStoreProvider.overrideWithValue(TokenStore(MemoryTabStorage())),
  ]);
  addTearDown(c.dispose);
  await c.read(sessionViewModelProvider.notifier).signIn(email: '$who@example.com', password: 'x', asAdmin: who == 'boss');
  await c.read(chatsViewModelProvider.future);
  return c;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<ProviderContainer> show(WidgetTester tester, Server s, String route, {Size size = const Size(1400, 900), String who = 'cat'}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final c = (await tester.runAsync(() => online(s, who: who)))!;
  await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const StudioApp()));
  c.read(routerProvider).go(route);
  await settle(tester);
  return c;
}

Chat chatOf(ProviderContainer c) => c.read(chatByIdProvider('c0'))!;

void main() {
  group('undo', () {
    test('goes back one more step each time', () async {
      final c = await online(Server());
      final ws = c.read(workspaceViewModelProvider('c0').notifier);
      final seen = <String>[];
      for (var i = 0; i < 3; i++) {
        await ws.undo();
        seen.add(chatOf(c).current!.html);
      }
      expect(seen, ['<p>B</p>', '<p>A</p>', '<p>A</p>']); // nothing before A
      expect(chatOf(c).revisions, hasLength(5));
    });

    test('takes back a revision restored by hand', () async {
      final c = await online(Server());
      final ws = c.read(workspaceViewModelProvider('c0').notifier);
      await ws.restore('A');
      await ws.undo();
      expect(chatOf(c).current!.html, '<p>C</p>');
    });
  });

  group('nothing typed is lost', () {
    final box = find.byType(TextField);
    String typed(WidgetTester t) => t.widget<TextField>(box.last).controller!.text;

    for (final (name, change) in [('there is no AI model', (Server s) => s.models = false), ('the models can’t be loaded', (Server s) => s.modelsBroken = true)]) {
      testWidgets('when $name', (tester) async {
        final s = Server();
        change(s);
        await show(tester, s, Routes.chat('c0'));
        await tester.enterText(box.last, 'Make it green');
        await tester.pump();
        await tester.tap(find.widgetWithText(StudioButton, 'Send'));
        await settle(tester);
        expect(typed(tester), 'Make it green');
        expect(find.byType(SnackBar), findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
      });
    }

    testWidgets('when looking at the files meanwhile', (tester) async {
      await show(tester, Server(), Routes.chat('c0'));
      await tester.enterText(box.last, 'Half a sente');
      await tester.tap(find.text('Files'));
      await settle(tester);
      await tester.tap(find.text('Chat'));
      await settle(tester);
      expect(typed(tester), 'Half a sente');
    });

    testWidgets('answers stay picked after a failed build', (tester) async {
      final s = Server(revisions: [], plan: true)..build = (502, {'detail': 'The model failed'});
      await show(tester, s, Routes.chat('c0'));
      await tester.tap(find.text('Mobile'));
      await tester.pump();
      for (var i = 0; i < 2; i++) {
        await tester.ensureVisible(find.text('Start building'));
        s.holdBuild = Completer(); // long enough for the preview to take over
        await tester.tap(find.text('Start building'));
        await settle(tester);
        expect(find.text('Start building'), findsNothing);
        s.holdBuild!.complete();
        await settle(tester);
        expect(find.textContaining('1 of 2 answered'), findsOneWidget);
      }
      expect([for (final b in s.built) b['answers']], [['Mobile', ''], ['Mobile', '']]);
      await tester.pump(const Duration(seconds: 10));
    });
  });

  test('a plan answered with a question instead of a screen can be approved again', () async {
    final c = await online(Server(revisions: [], plan: true));
    await c.read(workspaceViewModelProvider('c0').notifier).approve(1, const []);
    expect(chatOf(c).messages[1].plan!.waiting, isTrue);
    expect(chatOf(c).messages.last.text, 'Which bank?');
  });

  test('approving twice at once builds once', () async {
    final s = Server(revisions: [], plan: true);
    final c = await online(s);
    final ws = c.read(workspaceViewModelProvider('c0').notifier);
    await Future.wait([ws.approve(1, const []), ws.approve(1, const [])]);
    expect(s.built, hasLength(1));
    expect(chatOf(c).messages, hasLength(4));
  });

  test('sending says whether a screen came of it', () async {
    final s = Server();
    final c = await online(s);
    final dynamic ws = c.read(workspaceViewModelProvider('c0').notifier);
    expect(await ws.send('Make it green'), isFalse); // a question came back
    s.build = (200, {'reply': 'Done', 'revision': Server.rev('D', '<p>D</p>')});
    s.holdBuild = Completer();
    final first = ws.send('Make it green');
    await Future<void>.delayed(Duration.zero);
    expect(await ws.send('And blue'), isFalse); // still busy
    expect(await ws.restore('A'), isFalse);
    s.holdBuild!.complete();
    expect(await first, isTrue);
  });

  test('comments are done only once a screen came of them', () async {
    final s = Server();
    final c = await online(s);
    final ws = c.read(workspaceViewModelProvider('c0').notifier);
    await ws.sendComments('Bigger', ['k1'], resolve: true);
    expect(s.resolved, 0); // the model asked something
    s.build = (200, {'reply': 'Done', 'revision': Server.rev('D', '<p>D</p>')});
    await ws.sendComments('Bigger', ['k1'], resolve: false);
    expect(s.resolved, 0);
    s.build = (200, {'reply': 'Done', 'revision': Server.rev('E', '<p>E</p>')});
    await ws.sendComments('Bigger', ['k1'], resolve: true);
    expect(s.resolved, 1);
  });

  test('deleting a style during a build leaves the chat as it is', () async {
    final s = Server()..build = (200, {'reply': 'Green now', 'revision': Server.rev('D', '<p>D</p>')});
    s.holdBuild = Completer();
    final c = await online(s);
    final sending = c.read(workspaceViewModelProvider('c0').notifier).send('Make it green');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await c.read(stylesViewModelProvider.future);
    expect(await c.read(stylesViewModelProvider.notifier).delete('s1'), isNull);
    await c.read(chatsViewModelProvider.future);
    expect(chatOf(c).styleRemoved, isTrue);
    c.invalidate(chatsViewModelProvider); // even a full reload meanwhile
    await c.read(chatsViewModelProvider.future);
    s.holdBuild!.complete();
    await sending;
    expect([for (final m in chatOf(c).messages) m.text], containsAllInOrder(['loan screen', 'old answer', 'Green now']));
  });

  test('a chat the server won’t delete or rename comes back', () async {
    final c = await online(Server()..refuse = true);
    final chats = c.read(chatsViewModelProvider.notifier);
    await expectLater(chats.delete('c0'), throwsA(anything));
    await expectLater(chats.rename('c0', 'New'), throwsA(anything));
    await expectLater(chats.toggleArchived('c0'), throwsA(anything));
    expect((chatOf(c).title, chatOf(c).archived), ('Loan chat', false));
  });

  group('a search that is still on can be seen', () {
    testWidgets('in History', (tester) async {
      final c = await show(tester, Server(), Routes.history);
      await tester.enterText(find.byType(TextField), 'zzz');
      await settle(tester);
      c.read(routerProvider).go(Routes.settings);
      await settle(tester);
      c.read(routerProvider).go(Routes.history);
      await settle(tester);
      expect(find.text('zzz'), findsOneWidget);
    });

    testWidgets('in Admin, and it doesn’t hide people from the limits page', (tester) async {
      final c = await show(tester, Server(), Routes.adminUsers, who: 'boss');
      c.read(usersFilterProvider.notifier).query('asha');
      c.read(routerProvider).go(Routes.adminLimits);
      await settle(tester);
      expect(find.text('bina'), findsOneWidget);
      c.read(routerProvider).go(Routes.adminUsers);
      await settle(tester);
      expect(find.widgetWithText(TextField, 'asha'), findsOneWidget);
    });
  });

  testWidgets('buttons work with the keyboard', (tester) async {
    final pressed = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          const StudioButton(label: 'Off', onPressed: null),
          StudioButton(label: 'Go', onPressed: () => pressed.add('button')),
          StudioIconButton(icon: Icons.add, tooltip: 'Add', onPressed: () => pressed.add('icon')),
          NavRow(label: 'Row', onTap: () => pressed.add('row')),
        ]),
      ),
    ));
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space, LogicalKeyboardKey.enter]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(key);
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(pressed, ['button', 'icon', 'row']);
  });

  testWidgets('the password reminder comes back for the next person', (tester) async {
    final c = await show(tester, Server()..mustChange = true, Routes.settings);
    await tester.tap(find.byTooltip('Remind me later'));
    await settle(tester);
    expect(find.text('Change password'), findsNothing);
    await tester.runAsync(() async {
      await c.read(sessionViewModelProvider.notifier).signOut();
      await c.read(sessionViewModelProvider.notifier).signIn(email: 'dev@example.com', password: 'x');
    });
    await settle(tester);
    expect(find.text('Change password'), findsOneWidget);
  });

  testWidgets('on a phone a question stays in view; a new screen is shown', (tester) async {
    final s = Server();
    await show(tester, s, Routes.chat('c0'), size: const Size(420, 900));
    Future<void> ask() async {
      await tester.enterText(find.byType(TextField).last, 'Make it green');
      await tester.pump();
      await tester.tap(find.widgetWithText(StudioButton, 'Send'));
      await settle(tester);
    }

    await tester.tap(find.text('Chat').last);
    await settle(tester);
    await ask();
    expect(find.text('Which bank?'), findsOneWidget);
    s.build = (200, {'reply': 'Done', 'revision': Server.rev('D', '<p>D</p>')});
    await ask();
    expect(find.widgetWithText(StudioButton, 'Send'), findsNothing);
  });

  group('local mode on a shared device', () {
    const seed = DevAccounts(adminPassword: 'Test-Admin-Pass1!', userPassword: 'Test-User-Pass1!');
    final qwen = LlmProvider.blank(LlmKind.vllm).copyWith(name: 'Mine', baseUrl: 'http://10.0.0.5/v1', model: 'q', apiKey: 'k');

    test('a model added by one person is theirs; an admin’s is for everyone', () async {
      final client = MockClient((_) async => http.Response('{}', 200));
      final kv = MemoryStore();
      final d = LocalStudioDataSource(llm: LlmClient(client), probe: LlmProbe(client), store: kv, accounts: LocalAdminStore(kv, seed: seed), envModel: const DevModel());
      Future<void> user() => d.accounts.signIn(email: 'catdeo@gmail.com', password: 'Test-User-Pass1!', asAdmin: false);
      Future<void> admin() => d.accounts.signIn(email: seed.adminEmail, password: 'Test-Admin-Pass1!', asAdmin: true);

      await user();
      final mine = await d.saveLlmProvider(qwen);
      expect((await d.llmSettings()).activeId, mine.id);
      await admin();
      expect((await d.llmSettings()).providers, isEmpty);
      final shared = await d.saveLlmProvider(qwen.copyWith(name: 'Shared'));
      await d.setActiveLlm(shared.id);
      await user();
      final s = await d.llmSettings();
      expect({for (final p in s.providers) p.name: p.editable}, {'Mine': true, 'Shared': false});
      expect(s.activeId, mine.id); // the admin's choice is the admin's
      await expectLater(d.deleteLlmProvider(shared.id), throwsA(isA<ApiException>()));
    });

    test('another model of the same server can use its key, one elsewhere can’t', () async {
      final client = MockClient((_) async => http.Response('{}', 200));
      final kv = MemoryStore();
      final d = LocalStudioDataSource(llm: LlmClient(client), probe: LlmProbe(client), store: kv, accounts: LocalAdminStore(kv, seed: seed), envModel: const DevModel());
      await d.accounts.signIn(email: 'catdeo@gmail.com', password: 'Test-User-Pass1!', asAdmin: false);
      final keyed = await d.saveLlmProvider(qwen.copyWith(name: 'Keyed', apiKey: 'k'));
      expect((await d.saveLlmProvider(qwen.copyWith(name: 'Second', apiKey: null, copyKeyFrom: keyed.id))).hasApiKey, isTrue);
      expect((await d.saveLlmProvider(qwen.copyWith(name: 'Elsewhere', apiKey: null, baseUrl: 'http://10.0.0.9/v1', copyKeyFrom: keyed.id))).hasApiKey, isFalse);
    });

    test('models saved before this stay available', () async {
      final client = MockClient((_) async => http.Response('{}', 200));
      final kv = MemoryStore();
      await kv.setString('nj.llm.providers', jsonEncode([{...qwen.copyWith(id: 'm1', apiKey: null).toJson(includeId: true)}]));
      await kv.setString('nj.llm.active', 'm1');
      final d = LocalStudioDataSource(llm: LlmClient(client), probe: LlmProbe(client), store: kv, accounts: LocalAdminStore(kv, seed: seed), envModel: const DevModel());
      await d.accounts.signIn(email: 'catdeo@gmail.com', password: 'Test-User-Pass1!', asAdmin: false);
      final s = await d.llmSettings();
      expect((s.providers.single.editable, s.activeId), (true, 'm1'));
    });

    test('closing the tab signs out', () async {
      final kv = MemoryStore(), tab = MemoryTabStorage();
      LocalAdminStore open(TabStorage tab) => LocalAdminStore(kv, seed: seed, tab: tab);
      await open(tab).signIn(email: 'catdeo@gmail.com', password: 'Test-User-Pass1!', asAdmin: false);
      expect(await open(tab).currentUser(), isNotNull); // a refresh
      expect(await open(MemoryTabStorage()).currentUser(), isNull); // another tab
    });
  });

  test('a temperature in quotes can be pasted', () {
    final p = readProviders('{"base_url": "http://10.0.0.5/v1", "model": "q", "temperature": "0.3"}', LlmProvider.blank(LlmKind.vllm)).single;
    expect(p.tempHtml, 0.3);
  });

  test('a company name inside another address isn’t the company network', () {
    expect(looksSelfHosted('https://njgroup.openai.azure.com/v1'), isFalse);
    expect(looksSelfHosted('https://njgroup-evil.com/v1'), isFalse);
    expect(looksSelfHosted('https://qwen.njgroup.in/v1'), isTrue);
  });

  test('Aadhaar numbers without spaces are hidden too', () {
    expect(hidePersonalData('234567890123, 9876543210. Amount 125000, id 1234567, a.b@example.com.'), '[Aadhaar], [mobile]. Amount 125000, id 1234567, [e-mail].');
  });
}
