import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/services/prompts.dart';

import 'login_admin_test.dart' show pumpApp, signIn;
import 'outside_models_test.dart' show Server, button, chip, field, open, saved;
import 'widget_test.dart' show settle;

String text(WidgetTester t, String label) => t.widget<TextField>(field(label)).controller!.text;

Future<void> tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await settle(tester);
  await tester.tap(f);
  await settle(tester);
}

/// Typing stops, and the answer comes.
Future<void> wait(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 1));
  await settle(tester);
}

Map<String, dynamic> gemini = {'id': 'g', 'name': 'Company Gemini', 'kind': 'gemini', 'base_url': 'https://generativelanguage.googleapis.com/v1beta/openai', 'model': 'gemini-3.8-flash', 'has_api_key': true};

void main() {
  group('the models come by themselves', () {
    testWidgets('once a key is there, without a test', (tester) async {
      final s = Server(allowed: true, models: ['gemini-5-nova', 'gemini-5-nova-lite']);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      expect(s.listed, isEmpty);
      await tester.enterText(field('API key'), 'test-key-1');
      await tester.enterText(field('API key'), 'test-key-12');
      await wait(tester);
      expect([for (final b in s.listed) b['api_key']], ['test-key-12']); // once, when the typing stopped
      expect(s.sent, isEmpty);
      expect(chip('gemini-5-nova-lite'), findsOneWidget);
      expect(text(tester, 'Model name'), 'gemini-5-nova'); // the suggested one isn't on this key
    });

    testWidgets('a model name typed by hand stays', (tester) async {
      final s = Server(allowed: true, models: ['gemini-5-nova']);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tester.enterText(field('Model name'), 'my-own');
      await tester.enterText(field('API key'), 'test-key-1');
      await wait(tester);
      expect(text(tester, 'Model name'), 'my-own');
    });

    testWidgets('a refused key says why, and another one starts again', (tester) async {
      final s = Server(allowed: true, models: null);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tester.enterText(field('API key'), 'wrong-key');
      await wait(tester);
      expect(find.textContaining('refused the API key'), findsOneWidget);
      s.models = ['gemini-4-carbon'];
      await tester.enterText(field('API key'), 'right-key');
      await wait(tester);
      expect(find.textContaining('refused the API key'), findsNothing);
      expect(chip('gemini-4-carbon'), findsOneWidget);
    });

    testWidgets('all of a long list, with a search box', (tester) async {
      final s = Server(allowed: true, models: [for (var i = 0; i < 90; i++) 'gemini-x$i']);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tester.enterText(field('API key'), 'test-key-1');
      await wait(tester);
      expect(chip('gemini-x89'), findsOneWidget);
      await tester.enterText(field('Search 90 models'), 'X8');
      await settle(tester);
      expect(find.byType(ChoiceChip).evaluate().where((e) => ((e.widget as ChoiceChip).label as Text).data!.startsWith('gemini-x')).length, 11);
    });

    testWidgets('of a saved key when it is opened again', (tester) async {
      final s = Server(allowed: true, extra: [gemini]);
      await open(tester, s, Routes.aiModelEdit('g'));
      await wait(tester);
      expect((s.listed.single['id'], s.listed.single.containsKey('api_key')), ('g', false));
      expect(chip('gemini-4-carbon'), findsOneWidget);
      expect(text(tester, 'Model name'), 'gemini-3.8-flash');
    });

    testWidgets('the models of one service don’t stay for another', (tester) async {
      final s = Server(allowed: true);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tester.enterText(field('API key'), 'test-key-1');
      await wait(tester);
      await tap(tester, chip('Anthropic Claude'));
      await wait(tester);
      expect(chip('gemini-4-carbon'), findsNothing);
      expect(s.listed.length, 1); // no key, nothing to ask
    });
  });

  group('Sign in with Google', () {
    const done = {'installed': true, 'busy': false, 'signed_in': true, 'error': '', 'projects': [{'id': 'nj-ui-123', 'name': 'NJ UI'}, {'id': 'other-456', 'name': 'Other'}]};

    testWidgets('then pick the project; its models come', (tester) async {
      final s = Server(allowed: true, afterSignIn: done);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tap(tester, find.text('Google sign-in'));
      await tap(tester, button('Sign in with Google'));
      expect(s.sent.single.$1, 'POST /api/llm/google/sign-in');
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 2));
        await settle(tester);
      }
      expect(find.textContaining('Signed in'), findsOneWidget);
      await tap(tester, chip('Other'));
      await wait(tester);
      expect(text(tester, 'Project ID'), 'other-456');
      expect((s.listed.last['project'], s.listed.last['google_sign_in']), ('other-456', 'pc'));
      await tap(tester, button('Save'));
      expect((saved(s).single['kind'], saved(s).single['project']), ('geminiCloud', 'other-456'));
    });

    testWidgets('says when Google’s tool is missing, or why it failed', (tester) async {
      final s = Server(allowed: true, google: const {'installed': false, 'busy': false, 'signed_in': false, 'error': '', 'projects': []});
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tap(tester, find.text('Google sign-in'));
      expect(find.textContaining('isn’t installed'), findsOneWidget);
      expect(button('Sign in with Google'), findsNothing);
      s.google = const {'installed': true, 'busy': false, 'signed_in': false, 'error': 'The user said no', 'projects': []};
      await tap(tester, button('Check again'));
      expect(find.text('The user said no'), findsOneWidget);
    });
  });

  group('where to find each value', () {
    testWidgets('from the form, for this service, without losing what was typed', (tester) async {
      await open(tester, Server(allowed: true), Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tester.enterText(field('Display name'), 'My Gemini');
      await tap(tester, button('Where do I find these?'));
      expect(find.textContaining('aistudio.google.com/api-keys'), findsOneWidget);
      expect(find.textContaining('platform.claude.com'), findsNothing);
      await tap(tester, find.text('Close'));
      expect(text(tester, 'Display name'), 'My Gemini');
    });

    for (final size in const [Size(1440, 1400), Size(390, 844)]) {
      testWidgets('all of them on one page, ${size.width.toInt()} wide', (tester) async {
        final c = await open(tester, Server(allowed: true), Routes.aiModels, size: size);
        await tap(tester, button('Where to find the values'));
        expect(c.read(routerProvider).state.uri.path, Routes.aiModelHelp);
        for (final (title, value) in [('Company Qwen server', 'Base URL'), ('Google Gemini with an API key', 'API key'), ('Gemini with a Google Cloud file', 'Region'), ('Gemini with the Google sign-in', 'Project ID'), ('Anthropic Claude', 'API key'), ('OpenAI (Codex)', 'API key')]) {
          expect(find.text(title, skipOffstage: false), findsOneWidget);
          expect(find.text(value, skipOffstage: false), findsWidgets);
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('only HTML is made, so nothing is set for Flutter code', (tester) async {
    await open(tester, Server(), Routes.aiModelEdit('new'));
    expect(find.text('HTML prototype'), findsOneWidget);
    expect(find.textContaining('Flutter'), findsNothing);
  });

  test('program code is no screen, and the screen behind it is found', () {
    const code = '```dart\nfinal List<int> x = [];\n```';
    expect(extractHtml(code).html, isNull);
    expect(extractHtml('$code\nAnd:\n```html\n<div>Hi</div>\n```').html, contains('<div>Hi</div>'));
  });

  group('the sign-in page', () {
    testWidgets('is empty again after signing in', (tester) async {
      await pumpApp(tester);
      final boxes = [for (final l in ['Work email', 'Password']) tester.widget<TextField>(field(l))];
      expect([for (final b in boxes) b.autofillHints], [null, null]); // an empty list is not enough: the browser would keep and offer them
      await signIn(tester, email: 'catdeo@gmail.com', password: 'Test-User-Pass1!');
      expect(find.text('What screen do you need?'), findsOneWidget);
      expect([for (final b in boxes) b.controller!.text], ['', '']);
    });

    testWidgets('keeps what was typed when it was wrong', (tester) async {
      await pumpApp(tester);
      await signIn(tester, email: 'catdeo@gmail.com', password: 'Nope-nope-1!');
      expect(text(tester, 'Work email'), 'catdeo@gmail.com');
    });
  });
}
