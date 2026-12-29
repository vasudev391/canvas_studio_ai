import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';

import 'hardening_test.dart' show Server, chatOf, online, settle, show;
import 'retry_drop_logout_test.dart' show dropped, failed, screen;

Map<String, dynamic> planJson({List<int> built = const [], String status = 'waiting'}) => {
      'status': status,
      'summary': 'A loan app',
      'files': [{'name': 'Login.docx', 'summary': 'Sign in with OTP'}, {'name': 'Loan.xlsx', 'summary': 'Form and EMI'}],
      'screens': [
        {'name': 'Login', 'purpose': 'Sign in', 'from': 'Login.docx'},
        {'name': 'Loan form', 'purpose': 'Pick an amount', 'from': 'Loan.xlsx'},
        {'name': 'EMI table', 'purpose': 'See the EMI', 'from': 'Loan.xlsx'},
      ],
      if (built.isNotEmpty) 'built': built,
    };

const me = {'id': 'u1', 'sender': 'user', 'text': 'Make these'};
Map<String, dynamic> planMessage({List<int> built = const [], String status = 'waiting'}) => {'id': 'p1', 'sender': 'ai', 'text': 'A loan app', 'plan': planJson(built: built, status: status)};
const yes = {'id': 'u2', 'sender': 'user', 'text': 'Approved the plan. Build it.'};
const ready = {'id': 'a2', 'sender': 'ai', 'text': 'All 3 screens are ready', 'revision': 'A'};

/// The studio server with one chat, and work going on in it.
class Studio extends Server {
  Studio(this.messages, {this.saved = const []}) : super(revisions: []) {
    first = (r) async {
      asked.add('${r.method} ${r.url.path}');
      final body = r.body.isEmpty ? const {} : jsonDecode(r.body) as Map;
      switch (r.url.path) {
        case '/api/chats' when r.method == 'GET':
          return (200, {'chats': [chat]});
        case '/api/chats/c0' when r.method == 'GET':
          return (200, chat);
        case '/api/chats/c0/progress':
          seen.add(r.url.queryParameters['seen']);
          return (200, progress.isEmpty ? {'working': false} : progress.length == 1 ? progress.single : progress.removeAt(0));
        case '/api/chats/c0/stop':
          onStop?.call();
          return (200, {'stopped': true});
        case '/api/plan-ui':
          planned.add(body);
          await holdPlan?.future;
          return planAnswer;
        case '/api/generate-ui' when lost:
          throw http.ClientException('Connection closed');
      }
      return null;
    };
  }
  List<Map<String, dynamic>> messages, saved;
  Map<String, dynamic> get chat => {'id': 'c0', 'title': 'Loan chat', 'updated_at': '2026-01-01T00:00:00Z', 'messages': messages, 'revisions': saved};
  final asked = <String>[], seen = <String?>[], planned = <Map>[];
  List<Map<String, dynamic>> progress = [];
  (int, Map<String, dynamic>) planAnswer = (200, {'message_id': 'p1', 'plan': planJson()});
  Completer<void>? holdPlan;
  void Function()? onStop;
  bool lost = false; // the connection breaks while the server works on
}

Map<String, dynamic> working(int done, {Map<String, dynamic>? page}) => {
      'working': true,
      'kind': 'build',
      'screens': [for (final (i, n) in ['Login', 'Loan form', 'EMI table'].indexed) {'name': n, 'state': i < done ? 'done' : i == done ? 'building' : 'waiting'}],
      'revision': page,
    };

WorkspaceViewModel vmOf(ProviderContainer c) => c.read(workspaceViewModelProvider('c0').notifier);
WorkspaceState stateOf(ProviderContainer c) => c.read(workspaceViewModelProvider('c0'));
Future<void> until(bool Function() done) async {
  for (var i = 0; i < 300 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue);
}

void main() {
  setUp(() => WorkspaceViewModel.pollEvery = const Duration(milliseconds: 5));
  tearDown(() => WorkspaceViewModel.pollEvery = const Duration(seconds: 2));

  group('Several files', () {
    testWidgets('the plan says what each file is, where each screen comes from, and asks for all', (tester) async {
      await show(tester, Studio([me, planMessage()]), Routes.chat('c0'), size: const Size(1400, 2000));
      expect(find.textContaining('Sign in with OTP', findRichText: true), findsOneWidget);
      expect(find.textContaining('from Login.docx', findRichText: true), findsOneWidget);
      expect(find.text('Shall I make the UI for all 3 screens?'), findsOneWidget);
      expect(find.text('Start building'), findsOneWidget);
    });

    testWidgets('a build that stopped halfway asks to go on', (tester) async {
      await show(tester, Studio([me, planMessage(built: [0, 1]), yes, {'sender': 'ai', 'text': 'The model failed', 'error': true}], saved: [Server.rev('A', '<p>2</p>')]), Routes.chat('c0'), size: const Size(1400, 2000));
      expect(find.text('2 of 3 screens are ready. Shall I go on?'), findsOneWidget);
      expect(find.text('Go on'), findsOneWidget);
    });
  });

  group('One screen at a time', () {
    test('each finished screen is shown while the next one is made', () async {
      final s = Studio([me, planMessage()])
        ..holdBuild = Completer()
        ..build = (200, {'reply': 'All 3 screens are ready', 'revision': Server.rev('A', '<p>3</p>')})
        ..progress = [working(0), working(1, page: Server.rev('A', '<p>1</p>')), working(2, page: Server.rev('A', '<p>2</p>'))];
      final c = await online(s);
      final done = vmOf(c).approve(1, const []);
      await until(() => chatOf(c).current?.html == '<p>2</p>');
      expect([for (final x in chatOf(c).messages.last.steps.skip(1)) (x.label, x.done, x.waiting)], [('Login', true, false), ('Loan form', true, false), ('EMI table', false, false)]);
      await until(() => s.seen.contains('2')); // a page it has isn't sent again
      s.holdBuild!.complete();
      expect(await done, isTrue);
      expect([for (final r in chatOf(c).revisions) (r.id, r.html)], [('A', '<p>3</p>')]);
      expect(chatOf(c).messages.last.revision, 'A');
    });

    test('when one fails the finished ones stay, and Resend goes on', () async {
      final s = Studio([me, planMessage()])..build = (502, {'detail': '2 of 3 screens are ready and saved.'});
      final c = await online(s);
      s.messages = [me, planMessage(built: [0, 1]), yes, {'id': 'e', 'sender': 'ai', 'text': '2 of 3 screens are ready and saved.', 'error': true}];
      s.saved = [Server.rev('A', '<p>2</p>')];
      expect(await vmOf(c).approve(1, const []), isFalse);
      expect(chatOf(c).current!.html, '<p>2</p>');
      expect(chatOf(c).messages, hasLength(4));
      expect(chatOf(c).messages[1].plan!.built, [0, 1]);
      s.build = (200, {'reply': 'All 3', 'revision': Server.rev('B', '<p>3</p>')});
      expect(await vmOf(c).retry(), isTrue);
      expect((s.built.last['plan_message_id'], s.built.last['retry']), ('p1', true));
      expect(chatOf(c).messages.map((m) => m.text), ['Make these', 'A loan app', startsWith('Approved the plan'), 'All 3']);
    });
  });

  group('Work goes on at the server', () {
    test('after a lost connection', () async {
      final s = Studio([me, planMessage()])
        ..lost = true
        ..progress = [working(0), working(2, page: Server.rev('A', '<p>2</p>')), {'working': false}];
      final c = await online(s);
      s.messages = [me, planMessage(status: 'approved'), yes, ready];
      s.saved = [Server.rev('A', '<p>3</p>')];
      expect(await vmOf(c).approve(1, const []), isTrue);
      expect(chatOf(c).current!.html, '<p>3</p>');
      expect(chatOf(c).messages.last.text, 'All 3 screens are ready');
      expect(stateOf(c).generating, isFalse);
    });

    test('but when the server is gone too, the error is shown', () async {
      final s = Studio([me, planMessage()])..lost = true;
      final c = await online(s);
      expect(await vmOf(c).approve(1, const []), isFalse);
      expect(chatOf(c).messages.last.error, isTrue);
      expect(chatOf(c).messages[1].plan!.waiting, isTrue);
    });

    testWidgets('and is shown again after a refresh', (tester) async {
      final s = Studio([me, planMessage(status: 'approved'), yes])..progress = [working(1, page: Server.rev('A', '<p>1</p>'))];
      final c = await show(tester, s, Routes.chat('c0'));
      expect(stateOf(c).generating, isTrue);
      expect(find.text('Loan form'), findsWidgets);
      expect(chatOf(c).current!.html, '<p>1</p>');
      s
        ..messages = [me, planMessage(status: 'approved'), yes, ready]
        ..saved = [Server.rev('A', '<p>3</p>')]
        ..progress = [];
      await settle(tester);
      await settle(tester);
      expect(stateOf(c).generating, isFalse);
      expect(chatOf(c).messages, hasLength(4));
      expect(find.textContaining('All 3 screens are ready', findRichText: true), findsWidgets);
    });

    testWidgets('a chat that has its answer isn’t asked about', (tester) async {
      final s = Studio([me, planMessage()]);
      await show(tester, s, Routes.chat('c0'));
      expect(s.asked.where((a) => a.contains('progress')), isEmpty);
    });
  });

  group('Stop', () {
    testWidgets('takes the place of Send while the AI works', (tester) async {
      final s = Studio([me, planMessage()])
        ..holdPlan = Completer()
        ..planAnswer = (409, {'detail': 'You stopped this.'});
      s.onStop = () => s.holdPlan!.complete();
      final c = await show(tester, s, Routes.chat('c0'));
      expect(find.byTooltip('Stop'), findsNothing);
      await tester.runAsync(() async => unawaited(vmOf(c).send('Make the login blue')));
      await settle(tester);
      await tester.tap(find.byTooltip('Stop'));
      await settle(tester);
      expect(s.asked, contains('POST /api/chats/c0/stop'));
      final last = chatOf(c).messages.last;
      expect((last.text, last.error, last.pending), ('You stopped this.', true, false));
      expect(find.text('Resend'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('works beside a preview too', (tester) async {
      final s = Studio([me, planMessage(status: 'approved'), yes, ready], saved: [Server.rev('A', '<p>1</p>')])..holdBuild = Completer();
      final c = await show(tester, s, Routes.chat('c0'));
      await tester.runAsync(() async => unawaited(vmOf(c).send('Make the login blue')));
      await settle(tester);
      expect(find.byTooltip('Stop'), findsOneWidget);
      s.build = failed;
      s.holdBuild!.complete();
      await settle(tester);
      expect(find.byTooltip('Stop'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    test('ends the reading of files at once', () async {
      final reading = Completer<(int, Map<String, dynamic>)>();
      final s = Studio([me]);
      final usual = s.first!;
      s.first = (r) => r.url.path == '/api/read-part' ? reading.future : usual(r);
      final c = await online(s);
      final long = [for (var i = 0; i < 4000; i++) 'Rule $i of the loan form is that the amount is checked.'].join('\n');
      await vmOf(c).attach([dropped('srs.txt', long)]);
      final done = vmOf(c).send('Plan this');
      await until(() => chatOf(c).messages.last.steps.any((x) => x.label.startsWith('Reading')));
      await vmOf(c).stop();
      await done.timeout(const Duration(seconds: 2));
      expect(chatOf(c).messages.last.text, 'You stopped this.');
      expect(s.planned, isEmpty);
      reading.complete((200, {'text': 'x'}));
    });
  });

  group('My last message', () {
    final change = [me, planMessage(status: 'approved'), yes, ready, {'id': 'u3', 'sender': 'user', 'text': 'Title: Sign in'}, {'id': 'a3', 'sender': 'ai', 'text': 'Done', 'revision': 'B'}];
    final two = [Server.rev('A', '<p>A</p>'), Server.rev('B', '<p>B</p>')];

    testWidgets('can be edited and sent again', (tester) async {
      final s = Studio(change, saved: two)..build = screen('C');
      final c = await show(tester, s, Routes.chat('c0'));
      await tester.tap(find.byTooltip('Edit this message'));
      await settle(tester);
      final box = find.byType(TextField).last;
      expect(tester.widget<TextField>(box).controller!.text, 'Title: Sign in');
      expect(find.text('Editing your last message'), findsOneWidget);
      await tester.enterText(box, 'Title: Welcome');
      await tester.testTextInput.receiveAction(TextInputAction.newline);
      await tester.runAsync(() => vmOf(c).send('Title: Welcome'));
      await settle(tester);
      expect((s.built.single['prompt'], s.built.single['edit']), ('Title: Welcome', 'Title: Sign in'));
      expect(chatOf(c).messages.map((m) => m.text).skip(4), ['Title: Welcome', 'Done']);
      expect([for (final r in chatOf(c).revisions) (r.id, r.alternative)], [('A', false), ('B', true), ('C', false)]);
      expect(find.text('Editing your last message'), findsNothing);
      await vmOf(c).undo(); // skips the version that was replaced
      expect(jsonEncode(s.asked), contains('restore'));
    });

    testWidgets('cancel puts back what I was typing', (tester) async {
      final c = await show(tester, Studio(change, saved: two), Routes.chat('c0'));
      final box = find.byType(TextField).last;
      await tester.enterText(box, 'half a thought');
      await tester.tap(find.byTooltip('Edit this message'));
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(tester.widget<TextField>(box).controller!.text, 'half a thought');
      expect(chatOf(c).messages, hasLength(6));
    });

    testWidgets('keeps its files when edited', (tester) async {
      const file = {'id': 'f', 'name': 'Login.docx', 'mime': 'text/plain', 'size': 9};
      final s = Studio([{...me, 'attachments': [file]}, planMessage()]);
      final c = await show(tester, s, Routes.chat('c0'));
      vmOf(c).startEdit();
      await tester.runAsync(() => vmOf(c).send('Only the login'));
      await settle(tester);
      expect((s.planned.single['prompt'], s.planned.single['edit']), ('Only the login', 'Make these'));
      expect(s.planned.single['files'], isEmpty);
      expect(chatOf(c).messages, hasLength(2));
      expect(chatOf(c).messages.first.attachments.single.name, 'Login.docx');
    });

    testWidgets('an approval has no Edit', (tester) async {
      await show(tester, Studio(change.take(4).toList(), saved: [two.first]), Routes.chat('c0'));
      expect(find.byTooltip('Edit this message'), findsNothing);
    });

    testWidgets('has Resend when its answer failed', (tester) async {
      final s = Studio([...change.take(4), {'id': 'u3', 'sender': 'user', 'text': 'Make it blue'}, {'id': 'e', 'sender': 'ai', 'text': 'The model failed', 'error': true}], saved: [two.first])..build = screen('B');
      final c = await show(tester, s, Routes.chat('c0'));
      await tester.tap(find.text('Resend'));
      await settle(tester);
      expect((s.built.single['prompt'], s.built.single['retry']), ('Make it blue', true));
      expect(chatOf(c).messages.last.text, 'Done');
      expect(find.text('Resend'), findsNothing);
    });
  });

  testWidgets('every message can be copied', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await show(tester, Studio([me, planMessage()]), Routes.chat('c0'), size: const Size(1400, 2000));
    final buttons = find.byTooltip('Copy');
    expect(buttons, findsNWidgets(2));
    await tester.tap(buttons.first);
    await tester.pump();
    expect(find.byTooltip('Copied'), findsOneWidget);
    await tester.tap(find.byTooltip('Copy'));
    await tester.pump();
    copied.sort((a, b) => a.length - b.length);
    expect(copied.first, 'Make these');
    expect(copied.last, allOf(contains('A loan app'), contains('Loan form'), contains('from Loan.xlsx')));
    await tester.pump(const Duration(seconds: 5));
  });
}
