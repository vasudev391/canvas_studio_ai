import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/llm_probe.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';
import 'package:nj_ui_studio/data/sources/local_studio_data_source.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/features/welcome/view_model/welcome_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';
import 'package:nj_ui_studio/services/file_drop.dart';
import 'package:nj_ui_studio/services/file_service.dart';
import 'package:nj_ui_studio/services/llm_client.dart';

import 'hardening_test.dart' show Server, chatOf, online, settle, show;
import 'plan_first_test.dart' show accounts, builtAnswer, planJson;
import 'package:nj_ui_studio/core/config/dev_accounts.dart';

const failed = (502, {'detail': 'The model failed'});
(int, Map<String, dynamic>) screen(String id) => (200, {'reply': 'Done', 'revision': Server.rev(id, '<p>$id</p>')});

/// Local mode with a model whose answers come from [answers], one each.
Future<(ProviderContainer, List<String>)> local(List<String> answers) async {
  final asked = <String>[];
  final client = MockClient((r) async {
    if (r.url.path.endsWith('/models')) return http.Response(jsonEncode({'data': [{'id': 'q'}]}), 200);
    asked.add(r.body);
    final a = answers.removeAt(0);
    if (a == 'down') return http.Response('down', 500);
    return http.Response('data: ${jsonEncode({'choices': [{'delta': {'content': a}}]})}\n\ndata: [DONE]\n', 200, headers: {'content-type': 'text/event-stream'});
  });
  final kv = MemoryStore();
  final c = ProviderContainer(overrides: [
    dataSourceProvider.overrideWithValue(LocalStudioDataSource(
      llm: LlmClient(client),
      probe: LlmProbe(client),
      store: kv,
      accounts: LocalAdminStore(kv, seed: accounts),
      envModel: const DevModel(apiUrl: 'http://10.0.0.5:8000/v1/', model: 'q', apiKey: ''),
    )),
  ]);
  addTearDown(c.dispose);
  await c.read(sessionViewModelProvider.notifier).signIn(email: 'catdeo@gmail.com', password: 'Test-User-Pass1!');
  return (c, asked);
}

DroppedFile dropped(String name, String text) => DroppedFile(name: name, size: text.length, read: () async => Uint8List.fromList(utf8.encode(text)));

void main() {
  group('Retry', () {
    testWidgets('is offered on a failed answer, and replaces it', (tester) async {
      final s = Server()..build = failed;
      final c = await show(tester, s, Routes.chat('c0'));
      expect(find.text('Retry'), findsNothing);
      await tester.runAsync(() => c.read(workspaceViewModelProvider('c0').notifier).send('Make it green'));
      await settle(tester);
      s.build = screen('D');
      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect([for (final m in chatOf(c).messages) m.text], ['loan screen', 'old answer', 'Make it green', 'Done']);
      expect([for (final b in s.built) (b['prompt'], b['retry'])], [('Make it green', null), ('Make it green', true)]);
      expect(find.text('Retry'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    test('that fails again shows one error, and leaves new files in the chat box', () async {
      final s = Server()..build = failed;
      final c = await online(s);
      final ws = c.read(workspaceViewModelProvider('c0').notifier);
      await ws.send('Make it green');
      ws.addAttachments([Attachment(id: 'n', name: 'next.txt', mime: 'text/plain', size: 1, bytes: Uint8List(1), text: 'x')]);
      await ws.retry();
      expect(chatOf(c).messages.where((m) => m.error), hasLength(1));
      expect(chatOf(c).messages, hasLength(4));
      expect(s.built, hasLength(2));
      expect(s.built.last['files'], isEmpty);
      expect(c.read(workspaceViewModelProvider('c0')).attachments.single.name, 'next.txt');
    });

    test('builds an approved plan again with the same answers', () async {
      final s = Server(revisions: [], plan: true)..build = failed;
      final c = await online(s);
      final ws = c.read(workspaceViewModelProvider('c0').notifier);
      await ws.approve(1, const ['Mobile', 'No']);
      s.build = screen('A');
      expect(await ws.retry(), isTrue);
      expect([for (final b in s.built) b['plan_message_id']], ['p1', 'p1']);
      expect([for (final b in s.built) b['answers']], [['Mobile', 'No'], ['Mobile', 'No']]);
      expect(chatOf(c).messages, hasLength(4));
    });

    test('does nothing when the last answer is fine', () async {
      final s = Server();
      final c = await online(s);
      expect(await c.read(workspaceViewModelProvider('c0').notifier).retry(), isFalse);
      expect(s.built, isEmpty);
      expect(chatOf(c).messages, hasLength(2));
    });

    test('doesn’t read the files a second time', () async {
      final (c, asked) = await local(['Tab one is a form', 'Tab two is a list', 'no plan', jsonEncode(planJson)]);
      final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
      final ws = c.read(workspaceViewModelProvider(chat.id).notifier)
        ..addAttachments([Attachment(id: 'x', name: 'srs.xlsx', mime: 'application/x', size: 9, bytes: Uint8List(9), text: 'cells', parts: const [FilePart('Tab 1', text: 'a'), FilePart('Tab 2', text: 'b')])]);
      await ws.send('Plan this');
      expect(c.read(chatByIdProvider(chat.id))!.messages.last.error, isTrue);
      await ws.retry();
      final now = c.read(chatByIdProvider(chat.id))!.messages;
      expect(asked, hasLength(4)); // two tabs, the plan, the plan again
      expect(now, hasLength(2));
      expect([for (final f in now.last.plan!.findings) f.text], ['Tab one is a form', 'Tab two is a list']);
      expect('Notes on this file'.allMatches(asked.last), hasLength(1));
    });

    test('reads the files when that is what failed', () async {
      final (c, asked) = await local(['down', 'down', 'One', 'Two', jsonEncode(planJson), builtAnswer]);
      final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
      final ws = c.read(workspaceViewModelProvider(chat.id).notifier)
        ..addAttachments([Attachment(id: 'x', name: 'srs.xlsx', mime: 'application/x', size: 9, bytes: Uint8List(9), text: 'cells', parts: const [FilePart('Tab 1', text: 'a'), FilePart('Tab 2', text: 'b')])]);
      await ws.send('Plan this');
      await ws.retry();
      expect(asked, hasLength(5));
      expect(c.read(chatByIdProvider(chat.id))!.messages.last.plan, isNotNull);
    });

    test('asks for the file again when it is gone', () async {
      final (c, asked) = await local([]);
      final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
      const lost = Attachment(id: 'x', name: 'srs.pdf', mime: 'application/pdf', size: 9); // after a refresh
      c.read(chatsViewModelProvider.notifier).modify(chat.id, (x) => x.copyWith(messages: const [
            ChatMessage(sender: Sender.user, text: 'Plan this', attachments: [lost]),
            ChatMessage(sender: Sender.ai, text: 'That didn’t work', error: true),
          ]));
      expect(await c.read(workspaceViewModelProvider(chat.id).notifier).retry(), isFalse);
      expect(c.read(workspaceViewModelProvider(chat.id)).error, contains('srs.pdf'));
      expect(c.read(chatByIdProvider(chat.id))!.messages, hasLength(2));
      expect(asked, isEmpty);
    });
  });

  group('Dropping files', () {
    testWidgets('on a new chat attaches them', (tester) async {
      final c = await show(tester, Server(), Routes.newChat);
      final drops = c.read(fileDropsProvider);
      expect(drops.wanted, isTrue);
      drops.drag(true);
      await tester.pump();
      expect(find.text('Drop files here'), findsOneWidget);
      drops.drop([dropped('brd.txt', 'Fields: PAN'), dropped('notes.md', 'Hi')]);
      await settle(tester);
      expect(find.text('Drop files here'), findsNothing);
      expect([for (final a in c.read(welcomeViewModelProvider).attachments) (a.name, a.text)], [('brd.txt', 'Fields: PAN'), ('notes.md', 'Hi')]);
      expect(find.text('brd.txt'), findsOneWidget);
    });

    for (final (where, revisions) in [('a conversation', <String>[]), ('a chat with a screen', ['A'])]) {
      testWidgets('on $where attaches them', (tester) async {
        final c = await show(tester, Server(revisions: revisions), Routes.chat('c0'));
        c.read(fileDropsProvider).drop([dropped('brd.txt', 'Fields: PAN')]);
        await settle(tester);
        expect(c.read(workspaceViewModelProvider('c0')).attachments.single.name, 'brd.txt');
        expect(find.text('brd.txt'), findsOneWidget);
      });
    }

    testWidgets('while looking at the code shows the chat box with the file', (tester) async {
      final c = await show(tester, Server(), Routes.chat('c0'));
      await tester.tap(find.text('Code'));
      await settle(tester);
      c.read(fileDropsProvider).drop([dropped('brd.txt', 'x')]);
      await settle(tester);
      expect(find.text('brd.txt'), findsOneWidget);
    });

    testWidgets('a folder says what to do instead', (tester) async {
      final c = await show(tester, Server(), Routes.newChat);
      c.read(fileDropsProvider).drop([], folders: 1);
      await settle(tester);
      expect(find.textContaining('Add project'), findsOneWidget);
      expect(c.read(welcomeViewModelProvider).attachments, isEmpty);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a file that can’t be read says so, and the others are kept', (tester) async {
      final c = await show(tester, Server(), Routes.newChat);
      c.read(fileDropsProvider).drop([DroppedFile(name: 'gone.txt', size: 3, read: () async => throw Exception('gone')), dropped('ok.txt', 'x')]);
      await settle(tester);
      expect(find.textContaining('gone.txt'), findsOneWidget);
      expect([for (final a in c.read(welcomeViewModelProvider).attachments) a.name], ['ok.txt']);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('is not wanted on a page without a chat box', (tester) async {
      final c = await show(tester, Server(), Routes.settings);
      expect(c.read(fileDropsProvider).wanted, isFalse);
    });

    test('a huge file is not read', () async {
      var read = false;
      final (:files, :unreadable) = await FileService().readDropped([
        DroppedFile(name: 'big.pdf', size: FileService.maxBytes + 1, read: () async {
          read = true;
          return Uint8List(0);
        }),
      ]);
      expect((read, files.single.bytes, unreadable.length), (false, null, 0));
      expect(files.single.note, contains('Too large'));
    });
  });

  group('Pasting', () {
    for (final (where, route, revisions) in [('a new chat', Routes.newChat, <String>[]), ('a conversation', Routes.chat('c0'), <String>[]), ('a chat with a screen', Routes.chat('c0'), ['A'])]) {
      testWidgets('a screenshot in $where attaches it', (tester) async {
        final c = await show(tester, Server(revisions: revisions), route);
        expect(c.read(fileDropsProvider).paste([dropped('image.png', 'x')]), isTrue);
        await settle(tester);
        expect(find.textContaining('Pasted image'), findsOneWidget);
      });
    }

    testWidgets('copied files keeps their names, whatever text comes along', (tester) async {
      final c = await show(tester, Server(), Routes.newChat);
      expect(c.read(fileDropsProvider).paste([dropped('brd.txt', 'x'), dropped('image.png', 'y')], text: '/home/me/brd.txt'), isTrue);
      await settle(tester);
      expect([for (final a in c.read(welcomeViewModelProvider).attachments) a.name], ['brd.txt', 'image.png']);
    });

    testWidgets('a copied picture file is a file, though its path comes along as text', (tester) async {
      final c = await show(tester, Server(), Routes.newChat);
      expect(c.read(fileDropsProvider).paste([dropped('image.png', 'x')], text: '/home/me/image.png\n'), isTrue);
      await settle(tester);
      expect([for (final a in c.read(welcomeViewModelProvider).attachments) a.name], ['image.png']);
    });

    testWidgets('a folder says what to do instead', (tester) async {
      final c = await show(tester, Server(), Routes.newChat);
      expect(c.read(fileDropsProvider).paste([], text: '/home/me/app', folders: 1), isTrue);
      await settle(tester);
      expect(find.textContaining('use Add project'), findsOneWidget);
    });

    testWidgets('text or Excel cells stays text', (tester) async {
      final c = await show(tester, Server(), Routes.newChat);
      final drops = c.read(fileDropsProvider);
      expect(drops.paste([], text: 'A loan form'), isFalse);
      expect(drops.paste([dropped('image.png', 'a picture of the cells')], text: 'Name\tAmount'), isFalse);
      await settle(tester);
      expect(c.read(welcomeViewModelProvider).attachments, isEmpty);
    });

    testWidgets('on a page without a chat box does nothing', (tester) async {
      final c = await show(tester, Server(), Routes.settings);
      expect(c.read(fileDropsProvider).paste([dropped('image.png', 'x')]), isFalse);
    });
  });

  group('Log out in the top bar', () {
    for (final (name, size) in [('on a computer', const Size(1400, 900)), ('on a tablet', const Size(800, 1000)), ('on a phone', const Size(390, 800))]) {
      testWidgets(name, (tester) async {
        final c = await show(tester, Server(), Routes.newChat, size: size);
        final button = find.byTooltip('Log out');
        expect(tester.getCenter(button).dy, lessThan(60));
        expect(tester.getCenter(button).dx, greaterThan(size.width - 100));
        await tester.tap(button);
        await settle(tester);
        expect(c.read(sessionViewModelProvider).signedIn, isFalse);
        expect(c.read(routerProvider).state.uri.path, Routes.login);
      });
    }

    testWidgets('in the admin panel', (tester) async {
      final c = await show(tester, Server(), Routes.adminUsers, who: 'boss');
      await tester.tap(find.byTooltip('Log out'));
      await settle(tester);
      expect(c.read(sessionViewModelProvider).signedIn, isFalse);
    });
  });
}
