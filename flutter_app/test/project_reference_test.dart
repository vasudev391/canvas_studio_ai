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
import 'package:nj_ui_studio/core/network/api_client.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';
import 'package:nj_ui_studio/core/widgets/common.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/storage/tab_storage.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/llm_probe.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';
import 'package:nj_ui_studio/data/sources/local_studio_data_source.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/features/projects/view/reference_picker.dart';
import 'package:nj_ui_studio/features/projects/view_model/projects_view_model.dart';
import 'package:nj_ui_studio/features/welcome/view_model/welcome_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';
import 'package:nj_ui_studio/services/llm_client.dart';
import 'package:nj_ui_studio/services/project_folder.dart';

import 'plan_first_test.dart' show modelServer, accounts;
import 'widget_test.dart' show settle;

const colours = 'class C { static const primary = Color(0xFF0A4D8C); }\nfinal p = EdgeInsets.all(16);';

PickedFolder folder(String name, [String code = colours]) =>
    PickedFolder(name: name, files: [(path: 'pubspec.yaml', text: 'name: $name'), (path: 'lib/c.dart', text: code)], handle: 'handle of $name');

/// The person's PC: [chosen] is what they pick in the window.
class FakeFolders implements ProjectFolders {
  PickedFolder? chosen;
  bool refused = false;
  final kept = <String, PickedFolder>{};
  @override
  bool get remembers => true;
  @override
  Future<PickedFolder?> pick() async => chosen;
  @override
  Future<PickedFolder?> again(String projectId) async => refused ? throw const FolderException(FolderException.cantOpen) : kept[projectId];
  @override
  Future<void> remember(String projectId, PickedFolder f) async => kept[projectId] = f;
  @override
  Future<void> forget(String projectId) async => kept.remove(projectId);
}

ProviderContainer open(KeyValueStore kv, {FakeFolders? folders, List<Map<String, dynamic>>? sent, Future<void> Function()? hold}) {
  final server = modelServer(sent ?? []);
  final client = MockClient((r) async {
    if (hold != null) await hold();
    return http.Response.fromStream(await server.send(http.Request(r.method, r.url)..body = r.body));
  });
  final c = ProviderContainer(overrides: [
    if (folders != null) projectFoldersProvider.overrideWithValue(folders),
    dataSourceProvider.overrideWithValue(LocalStudioDataSource(
      llm: LlmClient(client), probe: LlmProbe(client), store: kv, accounts: LocalAdminStore(kv, seed: accounts),
      envModel: const DevModel(apiUrl: 'http://10.0.0.5:8000/v1/', model: 'qwen-vl', apiKey: 'sk-env'))),
  ]);
  addTearDown(c.dispose);
  return c;
}

Future<void> signIn(ProviderContainer c) => c.read(sessionViewModelProvider.notifier).signIn(email: 'catdeo@gmail.com', password: 'Test-User-Pass1!');

void main() {
  test('an existing chat keeps its project and its messages', () async {
    final kv = MemoryStore(), folders = FakeFolders()..chosen = folder('demo_app');
    final c = open(kv, folders: folders);
    await signIn(c);
    final p = (await c.read(projectsViewModelProvider.notifier).connect())!;
    final chats = c.read(chatsViewModelProvider.notifier);
    final chat = await chats.create(prompt: 'Loan', input: InputKind.prompt);
    await c.read(workspaceViewModelProvider(chat.id).notifier).send('Build the loan screen');
    final before = chats.byId(chat.id)!.messages.length;
    await chats.setReference(chat.id, projectId: p.id);

    final again = (await open(kv).read(chatsViewModelProvider.future)).single;
    expect((again.projectId, again.messages.length), (p.id, before));
    await expectLater(chats.setReference(chat.id, projectId: 'not-mine'), throwsA(anything));
    expect(chats.byId(chat.id)!.projectId, p.id); // the old one is back
  });

  test('the plan and the build both get the design; a removed project is not used', () async {
    final sent = <Map<String, dynamic>>[];
    final c = open(MemoryStore(), folders: FakeFolders()..chosen = folder('demo_app'), sent: sent);
    await signIn(c);
    final p = (await c.read(projectsViewModelProvider.notifier).connect())!;
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
    await c.read(chatsViewModelProvider.notifier).setReference(chat.id, projectId: p.id);
    final ws = c.read(workspaceViewModelProvider(chat.id).notifier);
    await ws.send('Build the loan screen');
    await ws.send('start');
    expect(sent, hasLength(2));
    for (final body in sent) {
      expect(jsonEncode(body['messages']), allOf(contains('primary #0A4D8C'), contains('Spacing scale: 16 px')));
    }
    await c.read(projectsViewModelProvider.notifier).delete(p.id);
    await ws.send('Make the button round');
    expect(jsonEncode(sent.last['messages']), contains('No reference project is selected'));
  });

  test('the design text is the same as the server’s', () {
    final p = DesignProfile.fromJson({
      'colors': [{'name': 'primary', 'hex': '#0A4D8C'}], 'font_family': 'Roboto',
      'type': [{'name': 'title', 'size': 16.0, 'weight': 400}], 'spacing': [8, 16], 'radii': [12],
      'widgets': [{'name': 'AppTextValue', 'kind': 'Widget', 'uses': 9, 'reuse': true}, {'name': 'OldCard', 'kind': 'Card', 'uses': 1, 'reuse': false}],
    });
    expect(p.toPrompt(), 'Colours (use only these): primary #0A4D8C\nFont: Roboto\nText sizes: title 16px\n'
        'Spacing scale: 8, 16 px\nCorner radius: 12 px\nExisting widgets to imitate: AppTextValue (Widget)\nDo not use: OldCard');
    expect(DesignProfile.empty.toPrompt(), '');
  });

  test('server mode sends the design and none of the code', () async {
    final log = <(String, String, Map<String, dynamic>)>[];
    final server = MockClient((r) async {
      http.Response ok(Object b) => http.Response(jsonEncode(b), 200, headers: {'content-type': 'application/json'});
      if (r.url.path == '/api/auth/login') return ok({'access': 'a', 'refresh': 'r', 'user': {'id': 'u', 'name': 'U', 'email': 'u@example.com', 'role': 'user', 'status': 'active'}});
      if (r.url.path.startsWith('/api/projects') && r.method != 'GET') {
        log.add((r.method, r.url.path, jsonDecode(r.body) as Map<String, dynamic>));
        return ok({'id': 'p1', 'name': 'demo_app', 'widget_count': 0});
      }
      return ok({'projects': [], 'chats': []});
    });
    final c = ProviderContainer(overrides: [
      appConfigProvider.overrideWithValue(const AppConfig(apiBaseUrl: 'http://s', localMode: false)),
      httpClientProvider.overrideWithValue(server),
      tokenStoreProvider.overrideWithValue(TokenStore(MemoryTabStorage())),
      projectFoldersProvider.overrideWithValue(FakeFolders()..chosen = folder('demo_app')),
    ]);
    addTearDown(c.dispose);
    await c.read(sessionViewModelProvider.notifier).signIn(email: 'u@example.com', password: 'x', asAdmin: false);
    await c.read(projectsViewModelProvider.future);
    await c.read(projectsViewModelProvider.notifier).connect();
    await c.read(projectsViewModelProvider.notifier).refresh('p1');
    expect(log.map((e) => '${e.$1} ${e.$2}'), ['POST /api/projects', 'PUT /api/projects/p1/profile']);
    for (final (_, _, body) in log) {
      expect((body['profile'] as Map)['colors'], [{'name': 'primary', 'hex': '#0A4D8C'}]);
      expect(jsonEncode(body), isNot(contains('EdgeInsets')));
    }
  });

  group('refresh', () {
    test('reads the folder again and keeps “Don’t reuse”', () async {
      final folders = FakeFolders()..chosen = folder('demo_app', 'class OldCard extends StatelessWidget {}');
      final c = open(MemoryStore(), folders: folders);
      await signIn(c);
      final vm = c.read(projectsViewModelProvider.notifier);
      final p = (await vm.connect())!;
      final repo = c.read(projectRepositoryProvider);
      await repo.setWidgetReuse(p.id, 'OldCard', false);
      folders.kept[p.id] = folder('demo_app', '$colours\nclass OldCard extends StatelessWidget {}\nclass NewCard extends StatelessWidget {}');
      expect((await vm.refresh(p.id))!.widgetCount, 2);
      final saved = await repo.designProfile(p.id);
      expect({for (final w in saved.widgets) w.name: w.reuse}, {'OldCard': false, 'NewCard': true});
      expect(saved.colors.single.name, 'primary');
      expect((await c.read(projectsViewModelProvider.future)), hasLength(1));
    });

    test('a refused or moved folder leaves the design as it was, and the next try asks for the folder', () async {
      final folders = FakeFolders()..chosen = folder('demo_app');
      final c = open(MemoryStore(), folders: folders);
      await signIn(c);
      final vm = c.read(projectsViewModelProvider.notifier);
      final p = (await vm.connect())!;
      folders.refused = true;
      await expectLater(vm.refresh(p.id), throwsA(isA<FolderException>().having((e) => '$e', 'text', 'Couldn’t open the folder. Choose it again.')));
      expect((await c.read(projectRepositoryProvider).designProfile(p.id)).colors, hasLength(1));
      expect(folders.kept, isEmpty);
      folders
        ..refused = false
        ..chosen = folder('something_else');
      await expectLater(vm.refresh(p.id), throwsA(isA<FolderException>())); // not this project
      expect((await c.read(projectRepositoryProvider).designProfile(p.id)).colors, hasLength(1));
    });

    test('a folder without Dart code saves nothing', () async {
      final c = open(MemoryStore(), folders: FakeFolders()..chosen = const PickedFolder(name: 'photos', files: []));
      await signIn(c);
      await expectLater(c.read(projectsViewModelProvider.notifier).connect(), throwsA(isA<FolderException>().having((e) => '$e', 'text', 'No Flutter code or design kit found in photos.')));
      expect(await c.read(projectsViewModelProvider.future), isEmpty);
    });
  });

  group('in the app', () {
    late ProviderContainer c;
    late ReferenceProject demo, plain;
    late Chat chat;
    Completer<void>? answering; // the AI answers when this completes

    Future<void> start(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final folders = FakeFolders();
      answering = null;
      c = open(MemoryStore(), folders: folders, hold: () async => answering?.future);
      await tester.runAsync(() async {
        await signIn(c);
        await c.read(chatsViewModelProvider.future);
        await c.read(projectsViewModelProvider.future);
        folders.chosen = folder('Demo_App');
        demo = (await c.read(projectsViewModelProvider.notifier).connect())!;
        folders.chosen = folder('Plain_App', 'class Nothing {}');
        plain = (await c.read(projectsViewModelProvider.notifier).connect())!;
        chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan screen', input: InputKind.prompt);
        await c.read(workspaceViewModelProvider(chat.id).notifier).send('Build the loan screen');
        await c.read(chatsViewModelProvider.notifier).create(prompt: 'Other chat', input: InputKind.prompt);
      });
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const StudioApp()));
      await settle(tester);
    }

    Future<void> go(WidgetTester tester, String path) async {
      c.read(routerProvider).go(path);
      await settle(tester);
    }

    String at() => c.read(routerProvider).routerDelegate.currentConfiguration.uri.path;
    Chat now() => c.read(chatByIdProvider(chat.id))!;

    Future<void> choose(WidgetTester tester, String name) async {
      await tester.tap(find.byType(ReferencePicker));
      await settle(tester);
      await tester.tap(find.descendant(of: find.byWidgetPredicate((w) => w is PopupMenuItem), matching: find.text(name)).last);
      await settle(tester);
    }

    testWidgets('choosing a project keeps the chat open', (tester) async {
      await start(tester);
      await go(tester, Routes.chat(chat.id));
      final before = now().messages.length;
      await choose(tester, 'Demo_App');
      expect((at(), now().projectId, now().messages.length), (Routes.chat(chat.id), demo.id, before));
      expect(find.text('Now using Demo_App'), findsOneWidget);
    });

    testWidgets('an empty design says so, a removed project too', (tester) async {
      await start(tester);
      await go(tester, Routes.chat(chat.id));
      await choose(tester, 'Plain_App');
      expect(find.text('Now using Plain_App, but no colours or widgets were found in it. Screens will look neutral.'), findsOneWidget);
      await tester.runAsync(() => c.read(projectsViewModelProvider.notifier).delete(plain.id));
      await settle(tester);
      expect(find.descendant(of: find.byType(ReferencePicker), matching: find.text('Project removed')), findsOneWidget);
    });

    testWidgets('“Use as reference” goes back to the chat it came from', (tester) async {
      await start(tester);
      await go(tester, Routes.analysis(demo.id, chatId: chat.id));
      await tester.tap(find.text('Use as reference'));
      await settle(tester);
      expect((at(), now().projectId), (Routes.chat(chat.id), demo.id));

      await go(tester, Routes.analysis(demo.id, chatId: 'gone'));
      await tester.tap(find.text('Use as reference'));
      await settle(tester);
      expect((at(), c.read(activeProjectIdProvider)), (Routes.newChat, demo.id));
      // The sidebar still shows every chat.
      expect(find.text('Loan screen'), findsWidgets);
      expect(find.text('Other chat'), findsWidgets);
    });

    testWidgets('a project with hundreds of screens keeps the page short', (tester) async {
      await start(tester);
      late ReferenceProject big;
      await tester.runAsync(() async {
        (c.read(projectFoldersProvider) as FakeFolders).chosen = folder('Big_App', '$colours\n${[for (var i = 0; i < 300; i++) 'class S${i}Screen extends StatelessWidget {}'].join('\n')}');
        big = (await c.read(projectsViewModelProvider.notifier).connect())!;
      });
      await go(tester, Routes.analysis(big.id));
      expect(find.textContaining('Common widgets  300'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Architecture')).dy, lessThan(1500));
      expect(find.text('S99Screen'), findsNothing); // further down in its own list
      await tester.scrollUntilVisible(find.text('S99Screen'), 400, scrollable: find.descendant(of: find.byKey(const Key('widget list')), matching: find.byType(Scrollable)));
      expect(find.text('S99Screen'), findsOneWidget);
    });

    testWidgets('a project can be removed from its own page', (tester) async {
      await start(tester);
      await go(tester, Routes.analysis(demo.id));
      await tester.tap(find.text('Remove'));
      await settle(tester);
      expect(find.text('Remove Demo_App?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(c.read(projectsViewModelProvider).value, hasLength(2));

      await tester.tap(find.text('Remove'));
      await settle(tester);
      await tester.runAsync(() async {
        await tester.tap(find.text('Remove').last);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await settle(tester);
      expect(at(), Routes.projects);
      expect(c.read(projectsViewModelProvider).value!.map((p) => p.name), ['Plain_App']);
    });

    testWidgets('New chat starts without a project', (tester) async {
      await start(tester);
      c.read(activeProjectIdProvider.notifier).set(demo.id);
      await go(tester, Routes.chat(chat.id));
      await tester.tap(find.text('New chat').first);
      await settle(tester);
      expect((at(), c.read(activeProjectIdProvider)), (Routes.newChat, null));
      // Also when New chat is open already.
      c.read(activeProjectIdProvider.notifier).set(demo.id);
      await tester.tap(find.widgetWithText(StudioButton, 'New chat').first);
      await settle(tester);
      expect(c.read(activeProjectIdProvider), isNull);
    });

    testWidgets('the button waits while the AI is working', (tester) async {
      await start(tester);
      await go(tester, Routes.chat(chat.id));
      PopupMenuButton<String> button() => tester.widget(find.descendant(of: find.byType(ReferencePicker), matching: find.byType(PopupMenuButton<String>)));
      expect(button().enabled, isTrue);
      answering = Completer();
      late Future<void> sending;
      // Real time: the saved model is looked up before the message goes out.
      await tester.runAsync(() async {
        sending = c.read(workspaceViewModelProvider(chat.id).notifier).send('Add a table');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await settle(tester);
      expect(button().enabled, isFalse);
      await tester.runAsync(() async {
        answering!.complete();
        await sending;
      });
      await settle(tester);
      expect(button().enabled, isTrue);
    });
  });

  test('the project goes with the chat it was chosen for, not with the next one', () async {
    final c = open(MemoryStore(), folders: FakeFolders()..chosen = folder('demo_app'));
    await signIn(c);
    final p = (await c.read(projectsViewModelProvider.notifier).connect())!;
    c.read(activeProjectIdProvider.notifier).set(p.id);
    final id = await c.read(welcomeViewModelProvider.notifier).start('Loan screen');
    expect(c.read(chatByIdProvider(id!))!.projectId, p.id);
    expect(c.read(activeProjectIdProvider), isNull);
  });

  group('from Git', () {
    late List<Map<String, dynamic>> asked;
    late Map<String, dynamic>? saved;
    late bool private;

    Future<ProviderContainer> online() async {
      asked = [];
      saved = null;
      private = false;
      final server = MockClient((r) async {
        http.Response ok(Object b, [int status = 200]) => http.Response(jsonEncode(b), status, headers: {'content-type': 'application/json'});
        final p = r.url.path;
        final body = r.body.isEmpty ? const <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
        if (p == '/api/auth/login') return ok({'access': 'a', 'refresh': 'r', 'user': {'id': 'u', 'name': 'U', 'email': 'u@example.com', 'role': 'user', 'status': 'active'}});
        if (p == '/api/projects/clone') {
          asked.add(body);
          if (private && body['token'] != 'good') return ok({'detail': 'That repository is private.'}, 403);
          return ok({'name': 'app', 'files': [{'path': 'pubspec.yaml', 'text': 'name: demo_app'}, {'path': 'lib/c.dart', 'text': colours}]});
        }
        if (p.endsWith('/profile') && r.method == 'GET') return ok(saved!['profile'] as Object);
        if (p.startsWith('/api/projects') && r.method != 'GET') {
          saved = body;
          return ok({'id': 'p1', 'name': 'demo_app', 'widget_count': 0});
        }
        return ok({'projects': [], 'chats': [], 'styles': [], 'providers': []});
      });
      final c = ProviderContainer(overrides: [
        appConfigProvider.overrideWithValue(const AppConfig(apiBaseUrl: 'http://s', localMode: false)),
        httpClientProvider.overrideWithValue(server),
        tokenStoreProvider.overrideWithValue(TokenStore(MemoryTabStorage())),
        projectFoldersProvider.overrideWithValue(FakeFolders()),
      ]);
      addTearDown(c.dispose);
      await c.read(sessionViewModelProvider.notifier).signIn(email: 'u@example.com', password: 'x', asAdmin: false);
      return c;
    }

    test('adds the project and remembers its address, never the token', () async {
      final c = await online();
      final p = await c.read(projectsViewModelProvider.notifier).connectGit(url: ' https://git.example.com/app.git ', branch: 'main', token: 'good');
      expect(p!.name, 'demo_app');
      expect(asked.single, {'url': 'https://git.example.com/app.git', 'branch': 'main', 'token': 'good'});
      final profile = saved!['profile'] as Map<String, dynamic>;
      expect((profile['git_url'], profile['git_branch'], (profile['colors'] as List).length), ('https://git.example.com/app.git', 'main', 1));
      expect(jsonEncode(saved), isNot(contains('good')));
      expect(c.read(projectsViewModelProvider).value, hasLength(1));
    });

    test('Refresh reads the same repository and branch again', () async {
      final c = await online();
      final vm = c.read(projectsViewModelProvider.notifier);
      await vm.connectGit(url: 'https://git.example.com/app.git', branch: 'main', token: '');
      private = true;
      await expectLater(vm.refresh('p1'), throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 403)));
      await vm.refresh('p1', token: 'good');
      expect(asked.last, {'url': 'https://git.example.com/app.git', 'branch': 'main', 'token': 'good'});
      expect((saved!['profile'] as Map)['git_url'], 'https://git.example.com/app.git'); // still there for next time
    });

    testWidgets('the window asks for the address, and for a token when it is needed', (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = (await tester.runAsync(online))!;
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const StudioApp()));
      await settle(tester);
      c.read(routerProvider).go(Routes.projects);
      await settle(tester);
      private = true;
      await tester.tap(find.text('Add from Git'));
      await settle(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Repository address'), 'https://git.example.com/app.git');
      await tester.tap(find.widgetWithText(StudioButton, 'Add project'));
      await settle(tester);
      expect(find.text('That repository is private.'), findsOneWidget); // the window stays open
      await tester.enterText(find.widgetWithText(TextField, 'Access token (only for a private repository)'), 'good');
      await tester.tap(find.widgetWithText(StudioButton, 'Add project'));
      await settle(tester);
      expect(find.text('That repository is private.'), findsNothing);
      expect(c.read(routerProvider).routerDelegate.currentConfiguration.uri.path, Routes.analysis('p1'));
    });
  });

  test('a message sent while the choice is being saved waits for it', () async {
    final log = <String>[];
    final hold = Completer<void>();
    final server = MockClient((r) async {
      http.Response ok(Object b) => http.Response(jsonEncode(b), 200, headers: {'content-type': 'application/json'});
      final p = r.url.path;
      if (p == '/api/auth/login') return ok({'access': 'a', 'refresh': 'r', 'user': {'id': 'u', 'name': 'U', 'email': 'u@example.com', 'role': 'user', 'status': 'active'}});
      if (p == '/api/chats') return ok({'chats': [{'id': 'c1', 'title': 'Loan', 'messages': [], 'revisions': []}]});
      if (p == '/api/llm/providers') return ok({'providers': [{'id': 'm', 'name': 'Q', 'kind': 'vllm', 'base_url': 'http://q/v1', 'model': 'q'}], 'active_id': 'm'});
      if (p == '/api/chats/c1/reference') {
        await hold.future;
        log.add('saved');
        return ok({'id': 'c1', 'title': 'Loan', 'project_id': 'p1'});
      }
      if (p == '/api/plan-ui') {
        log.add('asked');
        return ok({'message_id': 'x', 'plan': null, 'reply': 'Which one?'});
      }
      return ok({});
    });
    final c = ProviderContainer(overrides: [
      appConfigProvider.overrideWithValue(const AppConfig(apiBaseUrl: 'http://s', localMode: false)),
      httpClientProvider.overrideWithValue(server),
      tokenStoreProvider.overrideWithValue(TokenStore(MemoryTabStorage())),
    ]);
    addTearDown(c.dispose);
    await c.read(sessionViewModelProvider.notifier).signIn(email: 'u@example.com', password: 'x', asAdmin: false);
    await c.read(chatsViewModelProvider.future);
    final saving = c.read(chatsViewModelProvider.notifier).setReference('c1', projectId: 'p1');
    final sending = c.read(workspaceViewModelProvider('c1').notifier).send('Loan screen');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(log, isEmpty);
    hold.complete();
    await Future.wait([saving, sending]);
    expect(log, ['saved', 'asked']);
    expect(c.read(chatByIdProvider('c1'))!.projectId, 'p1');
  });
}
