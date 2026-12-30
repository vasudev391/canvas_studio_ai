import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/network/api_client.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/widgets/html_preview.dart';
import 'package:nj_ui_studio/data/models/models.dart';

import 'collab_local_test.dart' show Demo;
import 'hardening_test.dart' show Server, settle, show;

const wide = Size(2000, 1000);

class Approving extends Server {
  Approving({this.permission = 'comment', this.approvals = const []}) {
    first = (r) async {
      final chat = {'id': 'c1', 'title': 'Loan', 'updated_at': '2026-01-01T00:00:00Z', 'messages': [], 'revisions': [Server.rev('A', '<p>A</p>'), Server.rev('B', '<p>B</p>')]};
      if (r.url.path == '/api/shared/c1') return (200, {...chat, 'permission': permission, 'owner_name': 'Asha'});
      if (!r.url.path.endsWith('/approvals')) return null;
      if (r.method == 'POST') {
        final body = jsonDecode(r.body) as Map;
        sent.add(body);
        approvals = body['approved'] == true ? [...approvals, by('Me', body['revision'] as String, mine: true)] : [for (final a in approvals) if (a['mine'] != true) a];
      }
      return (200, {'approvals': approvals});
    };
  }
  final String permission;
  List<Map<String, dynamic>> approvals;
  final sent = <Map>[];
  static Map<String, dynamic> by(String name, String revision, {bool mine = false}) => {'revision': revision, 'name': name, 'mine': mine, 'at': '2026-01-01T10:00:00Z'};
}

void main() {
  group('Approve a version', () {
    testWidgets('a reviewer approves the version on screen and can take it back', (tester) async {
      final s = Approving();
      await show(tester, s, Routes.sharedChat('c1'), size: wide);
      await tester.tap(find.text('Approve REV B'));
      await settle(tester);
      expect(s.sent.single, {'revision': 'B', 'approved': true});
      expect(find.text('Approve REV B'), findsNothing);
      await tester.tap(find.text('Approved by Me'));
      await settle(tester);
      await tester.tap(find.text('Take back my approval'));
      await settle(tester);
      expect(s.sent.last, {'revision': 'B', 'approved': false});
      expect(find.text('Approve REV B'), findsOneWidget);
    });

    testWidgets('someone who can only view sees it and can’t approve', (tester) async {
      await show(tester, Approving(permission: 'view'), Routes.sharedChat('c1'), size: wide);
      expect(find.textContaining('Fork REV B'), findsOneWidget);
      expect(find.textContaining('Approve'), findsNothing);
    });

    testWidgets('the owner sees who approved, for the version on screen', (tester) async {
      final s = Approving(approvals: [Approving.by('Neha', 'C'), Approving.by('Ravi', 'C'), Approving.by('Old', 'A')]);
      await show(tester, s, Routes.chat('c0'), size: wide);
      expect(find.text('Approved by Neha +1'), findsOneWidget);
      await tester.ensureVisible(find.text('Approved by Neha +1'));
      await tester.pump();
      await tester.tap(find.text('Approved by Neha +1'));
      await settle(tester);
      expect(find.textContaining('Ravi'), findsOneWidget);
      expect(find.textContaining('Old'), findsNothing);
      await tester.tap(find.text('Approve REV C too'));
      await settle(tester);
      expect(s.sent.single['revision'], 'C');
    });

    test('works the same in demo mode', () async {
      final d = Demo();
      await d.asCat();
      final id = await d.chat();
      await d.collab.share(id, email: 'johndeo@gmail.com', permission: SharePermission.comment);
      final rev = (await d.collab.sharedChat(id)).chat.current!.id;
      await d.asJohn();
      expect([for (final a in await d.collab.approve(id, rev, approved: true)) (a.revision, a.mine)], [(rev, true)]);
      expect(await d.collab.approve(id, rev, approved: true), hasLength(1));
      await d.asCat();
      expect([for (final a in await d.collab.approvals(id)) (a.name, a.mine)], [('John Deo', false)]);
      await expectLater(d.collab.approve(id, 'Z', approved: true), throwsA(isA<ApiException>()));
      await d.asJohn();
      expect(await d.collab.approve(id, rev, approved: false), isEmpty);
    });
  });

  group('PDF of all screens', () {
    tearDown(() {
      HtmlPreview.live = false;
      HtmlPreview.printScreens = (html, {required device, required title}) {};
    });

    testWidgets('prints the version and size on screen', (tester) async {
      HtmlPreview.live = true;
      final printed = <Object>[];
      HtmlPreview.printScreens = (html, {required device, required title}) => printed.add((html, device, title));
      await show(tester, Server(), Routes.chat('c0'), size: wide);
      await tester.tap(find.text('Download'));
      await settle(tester);
      await tester.tap(find.text('All screens · PDF'));
      await settle(tester);
      expect(printed.single, ('<p>C</p>', const Size(360, 760), 'Loan chat · REV C'));
      expect(find.textContaining('Save as PDF'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('is not offered where the app can’t print', (tester) async {
      await show(tester, Server(), Routes.chat('c0'), size: wide);
      await tester.tap(find.text('Download'));
      await settle(tester);
      expect(find.textContaining('.zip'), findsOneWidget);
      expect(find.text('All screens · PDF'), findsNothing);
    });
  });
}
