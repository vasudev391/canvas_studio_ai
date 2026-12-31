import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/app.dart';
import 'package:nj_ui_studio/core/config/app_config.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/storage/tab_storage.dart';
import 'package:nj_ui_studio/core/theme/studio_colors.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/features/chat/view/chat_composer.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/features/settings/view_model/settings_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view_model/notices_view_model.dart';
import 'package:nj_ui_studio/services/attention.dart';

import 'hardening_test.dart' show Server, settle;
import 'screens_test.dart' show Studio, vmOf;

class FakeAttention implements Attention {
  @override
  bool away = false;
  @override
  NoticePermission permission = NoticePermission.allowed;
  int asked = 0, rings = 0;
  final shown = <(String, String)>[];
  void Function()? open;
  @override
  Future<void> ask() async {
    asked++;
    permission = NoticePermission.allowed;
  }

  @override
  void notify(String title, String body, {required void Function() onOpen}) {
    shown.add((title, body));
    open = onOpen;
  }

  @override
  void ring() => rings++;
}

Future<(ProviderContainer, FakeAttention)> start(Server s) async {
  final a = FakeAttention();
  final c = ProviderContainer(retry: (_, __) => null, overrides: [
    appConfigProvider.overrideWithValue(const AppConfig(apiBaseUrl: 'http://s', localMode: false)),
    httpClientProvider.overrideWithValue(s.client),
    tokenStoreProvider.overrideWithValue(TokenStore(MemoryTabStorage())),
    deviceStorageProvider.overrideWithValue(MemoryTabStorage()),
    attentionProvider.overrideWithValue(a),
  ]);
  addTearDown(c.dispose);
  await c.read(sessionViewModelProvider.notifier).signIn(email: 'cat@example.com', password: 'x');
  await c.read(chatsViewModelProvider.future);
  return (c, a);
}

Future<(ProviderContainer, FakeAttention)> open(WidgetTester tester, Server s, String route, {Size size = const Size(1500, 1000)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final (c, a) = (await tester.runAsync(() => start(s)))!;
  await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const StudioApp()));
  c.read(routerProvider).go(route);
  await settle(tester);
  return (c, a);
}

Server screenComes() => Server()..build = (200, {'reply': 'Green now', 'revision': Server.rev('D', '<p>D</p>')});

void main() {
  group('how an answer ended', () {
    const me = ChatMessage(sender: Sender.user, text: 'x');
    ChatOutcome? of(ChatMessage m) => outcomeOf([me, m]);
    test('a screen or a report is done; a plan or an answer is my turn', () {
      expect(of(const ChatMessage(sender: Sender.ai, text: 'ok', revision: 'A')), ChatOutcome.done);
      expect(of(const ChatMessage(sender: Sender.ai, text: 'Form', plan: DesignPlan(summary: 'Form'))), ChatOutcome.yourTurn);
      expect(of(const ChatMessage(sender: Sender.ai, text: 'Which bank?')), ChatOutcome.yourTurn);
      expect(of(const ChatMessage(sender: Sender.ai, text: 'That didn’t work: x', error: true)), ChatOutcome.failed);
    });
    test('nothing while it works, after my own message, or when I stopped it', () {
      expect(of(const ChatMessage(sender: Sender.ai, text: '', pending: true)), isNull);
      expect(outcomeOf(const [me]), isNull);
      expect(outcomeOf(const []), isNull);
      expect(of(const ChatMessage(sender: Sender.ai, text: 'You stopped this.', error: true)), isNull);
    });
  });

  group('the sound and the browser’s notification', () {
    test('a sound every time; the notification only when I look at something else', () async {
      final (c, a) = await start(screenComes());
      c.read(noticesProvider.notifier).opened('c0');
      await vmOf(c).send('Make it green');
      expect((a.rings, a.shown.length), (1, 0));
      a.away = true;
      await vmOf(c).send('Make it blue');
      expect(a.rings, 2);
      expect(a.shown.single, ('Finished', 'Loan chat'));
    });

    test('says when it is my turn, and when it failed', () async {
      final s = Server();
      final (c, a) = await start(s);
      a.away = true;
      await vmOf(c).send('Make it green'); // asks which bank
      s.build = (502, {'detail': 'The model failed'});
      await vmOf(c).send('Any');
      expect([for (final n in a.shown) n.$1], ['Your turn', 'It didn’t work']);
    });

    test('both can be turned off', () async {
      final (c, a) = await start(screenComes());
      a.away = true;
      c.read(settingsViewModelProvider.notifier)
        ..setSound(false)
        ..setBrowserNotice(false);
      await vmOf(c).send('Make it green');
      expect((a.rings, a.shown.length, a.asked), (0, 0, 0));
      c.invalidate(settingsViewModelProvider); // a refresh
      expect((c.read(settingsViewModelProvider).sound, c.read(settingsViewModelProvider).browserNotice), (false, false));
    });

    test('permission is asked once, when the AI starts to work', () async {
      final (c, a) = await start(screenComes());
      a.permission = NoticePermission.notAsked;
      expect(a.asked, 0);
      await vmOf(c).send('Make it green');
      expect(a.asked, 1);
      a.permission = NoticePermission.notAsked; // closed without an answer
      await vmOf(c).send('Make it blue');
      expect(a.asked, 1);
    });

    test('blocked: only the sound', () async {
      final (c, a) = await start(screenComes());
      a
        ..away = true
        ..permission = NoticePermission.blocked;
      await vmOf(c).send('Make it green');
      expect((a.rings, a.shown.length, a.asked), (1, 0, 0));
    });

    test('silent when I stopped it', () async {
      final s = Server()..build = (409, {'detail': 'You stopped this.'});
      final (c, a) = await start(s);
      a.away = true;
      await vmOf(c).send('Make it green');
      expect((a.rings, a.shown.length), (0, 0));
    });

    test('a finished requirement check tells too', () async {
      final s = Studio([
        {'id': 'u', 'sender': 'user', 'text': 'x', 'attachments': [{'id': 'f', 'name': 'Loan.docx', 'mime': 'x', 'size': 1, 'kind': 'document'}]},
        {'id': 'a', 'sender': 'ai', 'text': 'ok', 'revision': 'A'},
      ], saved: [Server.rev('A', '<p>A</p>')]);
      final before = s.first!;
      s.first = (r) async => r.url.path.contains('check') ? (200, {'message_id': 'k', 'reply': 'All fine'}) : await before(r);
      final (c, a) = await start(s);
      await vmOf(c).checkRequirements();
      expect(a.rings, 1);
    });
  });

  group('in the app', () {
    testWidgets('on another page a message with Open leads to the chat', (tester) async {
      final s = screenComes()..holdBuild = Completer();
      final (c, _) = await open(tester, s, Routes.chat('c0'));
      final sent = vmOf(c).send('Make it green');
      c.read(routerProvider).go(Routes.newChat);
      await settle(tester);
      expect(find.byTooltip('The AI is working'), findsOneWidget); // in the chat list
      s.holdBuild!.complete();
      await tester.runAsync(() => sent);
      await settle(tester);
      expect(find.text('“Loan chat” is finished'), findsOneWidget);
      expect(find.byTooltip('Finished'), findsOneWidget);
      final color = tester.renderObject<RenderParagraph>(find.text('Open')).text.style!.color!;
      expect(color, StudioColors.of(tester.element(find.text('Open'))).accent); // readable on the message
      expect(tester.getRect(find.text('Open')).overlaps(tester.getRect(find.byType(ChatComposer))), isFalse);
      expect(tester.getRect(find.text('Open')).right, lessThan(tester.getRect(find.byType(ChatComposer)).left));
      await tester.tap(find.text('Open'));
      await settle(tester);
      expect(c.read(routerProvider).routerDelegate.currentConfiguration.uri.path, Routes.chat('c0'));
      expect(find.byTooltip('Finished'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('on a phone the message fits', (tester) async {
      final (c, _) = await open(tester, screenComes(), Routes.newChat, size: const Size(390, 800));
      await tester.runAsync(() => vmOf(c).send('Make it green'));
      await settle(tester);
      expect(find.text('Open').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('no such message in the chat itself', (tester) async {
      final (c, _) = await open(tester, screenComes(), Routes.chat('c0'));
      await tester.runAsync(() => vmOf(c).send('Make it green'));
      await settle(tester);
      expect(find.byType(SnackBar), findsNothing);
      expect(c.read(noticesProvider).marks, isEmpty);
    });

    testWidgets('the browser’s notification opens the chat', (tester) async {
      final (c, a) = await open(tester, screenComes(), Routes.newChat);
      a.away = true;
      await tester.runAsync(() => vmOf(c).send('Make it green'));
      a.open!();
      await settle(tester);
      expect(c.read(routerProvider).routerDelegate.currentConfiguration.uri.path, Routes.chat('c0'));
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('the next person sees nothing of it', (tester) async {
      final (c, _) = await open(tester, screenComes(), Routes.newChat);
      await tester.runAsync(() => vmOf(c).send('Make it green'));
      expect(c.read(noticesProvider).marks, isNotEmpty);
      await tester.runAsync(() => c.read(sessionViewModelProvider.notifier).signOut());
      expect(c.read(noticesProvider).marks, isEmpty);
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('under the last answer', () {
    testWidgets('finished, with what I can do next', (tester) async {
      await open(tester, Server(), Routes.chat('c0'));
      expect(find.text('Finished. REV C is ready.'), findsOneWidget);
      await tester.tap(find.text('Add another screen'));
      await settle(tester);
      final box = tester.widget<TextField>(find.byType(TextField).last);
      expect(box.controller!.text, 'Add a screen for ');
      expect(box.focusNode!.hasFocus, isTrue);
      await tester.enterText(find.byType(TextField).last, 'my own words');
      await tester.tap(find.text('Add another screen'));
      await settle(tester);
      expect(box.controller!.text, 'my own words'); // never written over
    });

    testWidgets('my turn, for a plan and for a question', (tester) async {
      final s = Server(revisions: [], plan: true);
      final (c, _) = await open(tester, s, Routes.chat('c0'));
      expect(find.text('Your turn. Answer above, or press Start building.'), findsOneWidget);
      await tester.tap(find.text('Change the plan'));
      await settle(tester);
      expect(tester.widget<TextField>(find.byType(TextField).last).focusNode!.hasFocus, isTrue);
      await tester.runAsync(() => vmOf(c).approve(1, const []));
      await settle(tester);
      expect(find.text('Your turn. The AI has answered.'), findsOneWidget);
      expect(find.textContaining('Answer above'), findsNothing); // only under the last one
    });

    testWidgets('a plan without questions asks for none, and a half-built one says Go on', (tester) async {
      Map<String, dynamic> plan(List<int> built) => {'id': 'p', 'sender': 'ai', 'text': 'x', 'plan': {'status': 'waiting', 'summary': 'x', 'screens': [{'name': 'A'}, {'name': 'B'}], 'built': built}};
      for (final (built, button) in [(<int>[], 'Start building'), ([0], 'Go on')]) {
        await open(tester, Studio([{'id': 'u', 'sender': 'user', 'text': 'x'}, plan(built)]), Routes.chat('c0'));
        expect(find.text(button), findsOneWidget);
        expect(find.text('Your turn. Press $button, or say what to change.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('nothing while it works; what to do when it failed', (tester) async {
      final s = Server()
        ..holdBuild = Completer()
        ..build = (502, {'detail': 'The model failed'});
      final (c, _) = await open(tester, s, Routes.chat('c0'));
      final sent = vmOf(c).send('Make it green');
      await settle(tester);
      expect(find.textContaining('Finished.'), findsNothing);
      s.holdBuild!.complete();
      await tester.runAsync(() => sent);
      await settle(tester);
      expect(find.text('It didn’t work. Press Resend to try again.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('fits on a phone', (tester) async {
      await open(tester, Server(), Routes.chat('c0'), size: const Size(390, 800));
      await tester.tap(find.text('Chat'));
      await settle(tester);
      expect(find.text('Finished. REV C is ready.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Settings has both switches, and says when the browser blocks it', (tester) async {
    final (c, a) = await open(tester, Server(), Routes.settings);
    await tester.ensureVisible(find.byKey(const Key('sound')));
    await tester.tap(find.byKey(const Key('sound')));
    await tester.tap(find.byKey(const Key('browser-notice')));
    await settle(tester);
    expect((c.read(settingsViewModelProvider).sound, c.read(settingsViewModelProvider).browserNotice), (false, false));
    a.permission = NoticePermission.notAsked;
    await tester.tap(find.byKey(const Key('browser-notice')));
    await settle(tester);
    expect((a.asked, c.read(settingsViewModelProvider).browserNotice), (1, true));
    a.permission = NoticePermission.blocked;
    c.read(settingsViewModelProvider.notifier).setSound(true);
    await settle(tester);
    expect(find.textContaining('blocked in this browser'), findsOneWidget);
  });
}
