import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/services/srs_check.dart';

import 'hardening_test.dart' show Server, chatOf, online, settle, show;
import 'screens_test.dart' show stateOf, vmOf;

const report = 'Requirement check of REV A: 1 of 3 done.\n'
    '✗ Show an error when the PAN is wrong — Login (Login.docx)\n'
    '✗ Show the EMI table (Loan.docx)\n'
    '✓ Sign in with OTP — Login (Login.docx)\n'
    '○ List the active loans — Dashboard (Loan.docx)\n'
    '\n'
    '1 point the AI named is not in your files, so I left it out.';

class Checked extends Server {
  Checked({this.said = const [], this.file = 'Login.docx', this.mime = 'application/msword'}) : super(revisions: ['A']) {
    first = (r) async {
      switch (r.url.path) {
        case '/api/chats' || '/api/chats/c0' when r.method == 'GET':
          final chat = {
            'id': 'c0', 'title': 'Loan chat', 'updated_at': '2026-01-01T00:00:00Z',
            'messages': [
              {'id': 'u', 'sender': 'user', 'text': 'Make it', 'attachments': [if (file.isNotEmpty) {'id': 'f', 'name': file, 'mime': mime, 'size': 9}]},
              {'id': 'a', 'sender': 'ai', 'text': 'Built it', 'revision': 'A'},
              ...said,
            ],
            'revisions': [Server.rev('A', '<p>A</p>')],
          };
          return (200, r.url.path == '/api/chats' ? {'chats': [chat]} : chat);
        case '/api/chats/c0/check-requirements':
          checks.add(jsonDecode(r.body) as Map);
          await hold?.future;
          return answer;
      }
      return null;
    };
  }
  final List<Map<String, dynamic>> said;
  final String file, mime;
  final checks = <Map>[];
  Completer<void>? hold;
  (int, Map<String, dynamic>) answer = (200, {'message_id': 'k', 'reply': report});
}

const check = 'Check requirements';
const said = {'id': 'k', 'sender': 'ai', 'text': report};

void main() {
  test('the report is read line by line', () {
    final r = SrsReport.parse(report)!;
    expect(r.revision, 'A');
    expect(r.title, '1 of 3 done');
    expect([for (final i in r.items) (i.status, i.text, i.screen, i.file)], [
      (SrsStatus.missing, 'Show an error when the PAN is wrong', 'Login', 'Login.docx'),
      (SrsStatus.missing, 'Show the EMI table', '', 'Loan.docx'),
      (SrsStatus.done, 'Sign in with OTP', 'Login', 'Login.docx'),
      (SrsStatus.notMade, 'List the active loans', 'Dashboard', 'Loan.docx'),
    ]);
    expect(r.notes, '1 point the AI named is not in your files, so I left it out.');
    expect(SrsReport.parse('Requirement checks are nice'), isNull);
    expect(SrsReport.parse('Requirement check of REV B: 0 of 1 done.\n✗ Pay (UPI)')!.items.single.text, 'Pay (UPI)'); // no file name
  });

  testWidgets('is offered on the newest screen and shows what is missing', (tester) async {
    final s = Checked()..hold = Completer();
    final c = await show(tester, s, Routes.chat('c0'), size: const Size(1400, 1600));
    await tester.tap(find.text(check));
    await tester.pump(const Duration(milliseconds: 50));
    expect(stateOf(c).generating, isTrue);
    expect(find.textContaining('Comparing REV A with your files'), findsOneWidget);
    s.hold!.complete();
    await settle(tester);
    expect(s.checks.single['provider_id'], 'm');
    expect(find.text('1 of 3 done'), findsOneWidget);
    expect(find.text('Show an error when the PAN is wrong'), findsOneWidget);
    expect(find.textContaining('AI can be wrong'), findsOneWidget);
    expect(chatOf(c).messages.last.id, 'k');
    expect(chatOf(c).revisions, hasLength(1));
  });

  testWidgets('Add it asks for that one, Add all for every missing one', (tester) async {
    final s = Checked(said: const [said])..build = (200, {'reply': 'Added', 'revision': Server.rev('B', '<p>B</p>')});
    await show(tester, s, Routes.chat('c0'), size: const Size(1400, 1600));
    expect(find.text('Add it'), findsNWidgets(2));
    await tester.tap(find.text('Add it').first);
    await settle(tester);
    expect(s.built.single['prompt'], 'Add this to the Login screen: Show an error when the PAN is wrong');
    expect(find.text('Add it'), findsNothing); // the screens changed since
    expect(find.text('Check again'), findsOneWidget);
  });

  testWidgets('Add all names every missing one with its screen', (tester) async {
    final s = Checked(said: const [said]);
    await show(tester, s, Routes.chat('c0'), size: const Size(1400, 1600));
    await tester.tap(find.text('Add all 2 missing'));
    await settle(tester);
    expect(s.built.single['prompt'], 'Add what is missing:\n- Show an error when the PAN is wrong (Login screen)\n- Show the EMI table');
  });

  testWidgets('a phone has room for it', (tester) async {
    await show(tester, Checked(said: const [said]), Routes.chat('c0'), size: const Size(360, 760));
    if (find.text('1 of 3 done').evaluate().isEmpty) {
      await tester.tap(find.text('Chat').last);
      await settle(tester);
    }
    expect(find.text('1 of 3 done'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (file, mime) in [('', ''), ('shot.png', 'image/png'), ('page.html', 'text/html')]) {
    testWidgets('is not offered with ${file.isEmpty ? 'no file' : file}', (tester) async {
      await show(tester, Checked(file: file, mime: mime), Routes.chat('c0'), size: const Size(1400, 1600));
      expect(find.text('View REV A'), findsOneWidget);
      expect(find.text(check), findsNothing);
    });
  }

  test('when it fails the chat is as before, and the reason is shown', () async {
    final s = Checked()..answer = (502, {'detail': 'The model is off'});
    final c = await online(s);
    await vmOf(c).checkRequirements();
    expect(chatOf(c).messages, hasLength(2));
    expect(stateOf(c).generating, isFalse);
    expect(stateOf(c).error, 'The model is off');
  });

  test('Stop leaves nothing behind and is no error', () async {
    final s = Checked()..answer = (409, {'detail': 'You stopped this. Nothing was changed.'});
    final c = await online(s);
    await vmOf(c).checkRequirements();
    expect(chatOf(c).messages, hasLength(2));
    expect(stateOf(c).error, isNull);
  });
}
