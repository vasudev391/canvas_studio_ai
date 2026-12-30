import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/widgets/html_preview.dart';
import 'package:nj_ui_studio/services/preview_bridge.dart';

import 'hardening_test.dart' show Server, chatOf, online, settle, show;
import 'screens_test.dart' show stateOf, vmOf;

const go = PickedPart(tag: 'button', open: '<button class="btn">', text: 'Continue', screen: 'Login', inside: 'Welcome Continue');
const wide = Size(1700, 1000);

void main() {
  setUp(() => HtmlPreview.live = true);
  tearDown(() => HtmlPreview.live = false);

  group('Tap a part to change it', () {
    test('says in words what was picked', () {
      expect(go.label, 'Button “Continue” on Login');
      expect(const PickedPart(tag: 'h2', text: 'My loans').label, 'Heading “My loans”');
      expect(const PickedPart(tag: 'input', open: '<input>', screen: 'Login screen').label, 'Field on Login screen');
      expect(const PickedPart(tag: 'div').label, 'Part');
    });

    test('names only that part to the AI', () {
      expect(go.request('Make it green'),
          'Make it green\n\nChange only this part of the Login screen, and nothing else that looks like it:\n<button class="btn">Continue</button>\nIt is inside: Welcome Continue');
      expect(const PickedPart(tag: 'input', open: '<input id="pan">').request('Wider'),
          'Wider\n\nChange only this part, and nothing else that looks like it:\n<input id="pan">');
    });

    test('what the page sends is cut and cleaned: the page is not ours', () {
      final p = PickedPart.of({'tag': 'BUTTON', 'open': '<button style="${'x' * 900}">', 'text': ' a\n\n b ${'c' * 500}', 'screen': 5})!;
      expect(p.tag, 'button');
      expect(p.open.length, lessThanOrEqualTo(300));
      expect(p.text, startsWith('a b ccc'));
      expect(p.text.length, lessThanOrEqualTo(80));
      expect(p.screen, '');
      expect(PickedPart.of({'tag': 'not a tag!'}), isNull);
      expect(PickedPart.of(const {}), isNull);
    });

    test('is sent with the next message, once', () async {
      final s = Server();
      final c = await online(s);
      vmOf(c).startPicking();
      expect(stateOf(c).picking, isTrue);
      vmOf(c).pick(go);
      expect((stateOf(c).picking, stateOf(c).part), (false, go));
      await vmOf(c).send('Make it green');
      expect(s.built.last['prompt'], go.request('Make it green'));
      expect(chatOf(c).messages[chatOf(c).messages.length - 2].text, go.request('Make it green'));
      expect(stateOf(c).part, isNull);
      await vmOf(c).send('Bigger title');
      expect(s.built.last['prompt'], 'Bigger title');
    });

    test('stays for my own message when the app sends one', () async {
      final s = Server();
      final c = await online(s);
      vmOf(c).pick(go);
      await vmOf(c).regenerate();
      expect(s.built.last['prompt'], 'Make a different version of the last change');
      expect(stateOf(c).part, go);
    });

    testWidgets('the picked part is shown above the chat box and can be taken off', (tester) async {
      final c = await show(tester, Server(), Routes.chat('c0'), size: wide);
      await tester.tap(find.byTooltip('Tap a part of the screen to change it'));
      await tester.pump();
      expect(stateOf(c).picking, isTrue);
      expect(find.text('Tap the part you want to change'), findsOneWidget);
      vmOf(c).pick(go);
      await settle(tester);
      expect(find.text('Tap the part you want to change'), findsNothing);
      expect(find.text('Button “Continue” on Login'), findsOneWidget);
      await tester.tap(find.byTooltip('Change the whole screen instead'));
      await settle(tester);
      expect(stateOf(c).part, isNull);
    });

    testWidgets('on a phone the chat opens after the tap', (tester) async {
      final c = await show(tester, Server(), Routes.chat('c0'), size: const Size(400, 800));
      expect(find.byType(TextField), findsNothing);
      vmOf(c).startPicking();
      vmOf(c).pick(go);
      await settle(tester);
      expect(find.text('Button “Continue” on Login'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an old revision can’t be picked from', (tester) async {
      final c = await show(tester, Server(), Routes.chat('c0'), size: wide);
      vmOf(c).startPicking();
      vmOf(c).viewRevision('A');
      await settle(tester);
      expect(stateOf(c).picking, isFalse);
      vmOf(c).startPicking();
      expect(stateOf(c).picking, isFalse);
    });
  });

  group('Empty, error and loading views', () {
    test('finds the views a page has', () {
      expect(viewsIn('<p>x</p>'), isEmpty);
      expect(viewsIn('<div data-view="normal"></div><div data-view=\'error\'></div><i DATA-VIEW=empty></i><i data-view="empty"></i>'), ['empty', 'error']);
    });

    testWidgets('are asked for when the page has none', (tester) async {
      final s = Server();
      await show(tester, s, Routes.chat('c0'), size: wide);
      await tester.tap(find.byTooltip('Empty, error and loading views'));
      await settle(tester);
      expect(find.text('Empty'), findsNothing);
      await tester.tap(find.text('Make the empty, error and loading views'));
      await settle(tester);
      expect(s.built.single['prompt'], contains('data-view="empty"'));
    });

    testWidgets('are switched when it has them', (tester) async {
      final s = Server(revisions: [])..extra.add(Server.rev('A', '<div data-view="normal">x</div><div data-view="empty">y</div><div data-view="error">z</div>'));
      final c = await show(tester, s, Routes.chat('c0'), size: wide);
      await tester.tap(find.byTooltip('Empty, error and loading views'));
      await settle(tester);
      expect(find.text('Make the loading view'), findsOneWidget);
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Empty'));
      await settle(tester);
      expect(stateOf(c).view, 'empty');
      expect(tester.widget<HtmlPreview>(find.byType(HtmlPreview)).view, 'empty');
      expect(find.text('View: Empty'), findsOneWidget);
    });
  });
}
