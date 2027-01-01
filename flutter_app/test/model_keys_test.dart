import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

Finder menus() => find.byType(DropdownMenu<String>);
/// What the dropdown has, with a space between them.
String offered(WidgetTester t, [int i = 0]) => t.widget<DropdownMenu<String>>(menus().at(i)).dropdownMenuEntries.map((e) => e.value).join(' ');
String chosen(WidgetTester t, [int i = 0]) => t.widget<TextField>(find.descendant(of: menus().at(i), matching: find.byType(TextField))).controller!.text;
Future<void> choose(WidgetTester tester, String model, [int i = 0]) async {
  await tap(tester, menus().at(i));
  await tester.tap(find.widgetWithText(MenuItemButton, model).hitTestable());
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
    testWidgets('before there is a key no model is named, for any service', (tester) async {
      final s = Server(allowed: true);
      await open(tester, s, Routes.aiModelEdit('new'));
      for (final (kind, first) in [('Google Gemini', 'API key'), ('Anthropic Claude', 'API key'), ('OpenAI (Codex)', 'API key'), ('Google Cloud file', 'service account file')]) {
        if (kind == 'Google Cloud file') await tap(tester, chip('Google Gemini'));
        await tap(tester, chip(kind));
        expect((offered(tester), chosen(tester)), ('', ''));
        expect(find.textContaining('$first first'), findsOneWidget, reason: kind);
        expect(find.textContaining(RegExp('carbon|flash|opus|gpt-')), findsNothing);
      }
      await tap(tester, chip('Ollama'));
      expect(text(tester, 'Model name'), '');
      expect(s.listed, isEmpty);
    });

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
      expect(offered(tester), 'gemini-5-nova gemini-5-nova-lite');
      expect(chosen(tester), ''); // the first one may not be in the plan of this key
      expect(find.textContaining('2 models'), findsOneWidget);

      await tap(tester, button('Save'));
      expect(find.text('Choose a model'), findsOneWidget);
      expect(saved(s), isEmpty);
      await choose(tester, 'gemini-5-nova-lite');
      expect(chosen(tester), 'gemini-5-nova-lite');
      await choose(tester, 'gemini-5-nova'); // another one takes its place
      await tap(tester, button('Save'));
      expect([for (final b in saved(s)) (b['model'], b['api_key'])], [('gemini-5-nova', 'test-key-12')]);
    });

    testWidgets('letters typed in the box search; they are never saved as a model', (tester) async {
      final s = Server(allowed: true, models: [for (var i = 0; i < 90; i++) 'gemini-x$i']);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tester.enterText(field('API key'), 'test-key-1');
      await wait(tester);
      await choose(tester, 'gemini-x7');
      await tap(tester, menus());
      await tester.enterText(find.descendant(of: menus(), matching: find.byType(TextField)), 'X8');
      await settle(tester);
      expect(find.text('gemini-x85').hitTestable(), findsOneWidget);
      expect(find.text('gemini-x1').hitTestable(), findsNothing);
      await tester.tap(field('Display name'), warnIfMissed: false); // closes the list
      await settle(tester);
      await tap(tester, field('Display name'));
      expect(chosen(tester), 'gemini-x7');
    });

    testWidgets('a name that isn’t in the list can be typed', (tester) async {
      final s = Server(allowed: true, models: ['gemini-5-nova']);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tap(tester, find.text('Type the name instead'));
      await tester.enterText(field('Model name'), 'my-own');
      await tester.enterText(field('API key'), 'test-key-1');
      await wait(tester);
      expect(text(tester, 'Model name'), 'my-own');
      await tap(tester, find.text('Choose from the list'));
      expect((chosen(tester), offered(tester)), ('my-own', 'my-own gemini-5-nova'));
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
      expect(offered(tester), 'gemini-4-carbon');
    });

    testWidgets('of a saved key when it is opened again', (tester) async {
      final s = Server(allowed: true, extra: [gemini]);
      await open(tester, s, Routes.aiModelEdit('g'));
      expect(chosen(tester), 'gemini-3.8-flash');
      await wait(tester);
      expect((s.listed.single['id'], s.listed.single.containsKey('api_key')), ('g', false));
      expect(offered(tester), 'gemini-4-carbon gemini-3.8-flash');
      expect(chosen(tester), 'gemini-3.8-flash');
    });

    testWidgets('the models of one service don’t stay for another', (tester) async {
      final s = Server(allowed: true);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tester.enterText(field('API key'), 'test-key-1');
      await wait(tester);
      await choose(tester, 'gemini-4-carbon');
      await tap(tester, chip('Anthropic Claude'));
      await wait(tester);
      expect((offered(tester), chosen(tester)), ('', ''));
      expect(s.listed.length, 1); // no key, nothing to ask
    });

    testWidgets('with another key, only a model it has too stays chosen', (tester) async {
      final s = Server(allowed: true);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tester.enterText(field('API key'), 'test-key-1');
      await wait(tester);
      await choose(tester, 'gemini-3.8-flash');
      s.models = ['gemini-3.8-flash', 'gemini-5-nova'];
      await tester.enterText(field('API key'), 'test-key-2');
      await wait(tester);
      expect(chosen(tester), 'gemini-3.8-flash');
      s.models = ['gemini-5-nova'];
      await tester.enterText(field('API key'), 'test-key-3');
      await wait(tester);
      expect((chosen(tester), offered(tester)), ('', 'gemini-5-nova'));
    });

    testWidgets('of a company server come with the test, in the same dropdown', (tester) async {
      final s = Server();
      await open(tester, s, Routes.aiModelEdit('new'));
      expect(menus(), findsNothing);
      await tester.enterText(field('Base URL'), 'http://10.0.0.5:8000/v1');
      await tap(tester, button('Test connection'));
      expect(offered(tester), 'gemini-4-carbon gemini-3.8-flash'); // what this pretend server has
      await choose(tester, 'gemini-3.8-flash');
      await tap(tester, button('Save'));
      expect(saved(s).single['model'], 'gemini-3.8-flash');
    });

    testWidgets('a pasted key alone is enough', (tester) async {
      final s = Server(allowed: true);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, button('Paste JSON or YAML'));
      await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'GEMINI_API_KEY: test-key-9');
      await tap(tester, button('Fill and test'));
      await wait(tester);
      expect(text(tester, 'API key'), 'test-key-9');
      expect((offered(tester), chosen(tester)), ('gemini-4-carbon gemini-3.8-flash', ''));
    });

    testWidgets('on a phone the dropdown fits', (tester) async {
      await open(tester, Server(allowed: true, models: ['gemini-${'long-' * 12}name']), Routes.aiModelEdit('new'), size: const Size(390, 844));
      await tap(tester, chip('Google Gemini'));
      await tester.enterText(field('API key'), 'test-key-1');
      await wait(tester);
      await tap(tester, menus());
      expect(tester.takeException(), isNull);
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
      await choose(tester, 'gemini-3.8-flash');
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

  testWidgets('signed in but no projects: the reason, and a way to look again', (tester) async {
    final s = Server(allowed: true, google: const {'installed': true, 'busy': false, 'signed_in': true, 'error': 'This Google account has no Google Cloud project.', 'projects': []});
    await open(tester, s, Routes.aiModelEdit('new'));
    await tap(tester, chip('Google Gemini'));
    await tap(tester, find.text('Google sign-in'));
    expect(find.textContaining('has no Google Cloud project'), findsOneWidget);
    s.google = const {'installed': true, 'busy': false, 'signed_in': true, 'error': '', 'projects': [{'id': 'nj-ui-123', 'name': 'NJ UI'}]};
    await tap(tester, button('Check again'));
    expect(chip('NJ UI'), findsOneWidget);
    expect(button('Check again'), findsNothing);
  });

  testWidgets('a saved key is said to be there, since its box is empty', (tester) async {
    await open(tester, Server(allowed: true, extra: [gemini]), Routes.aiModelEdit('g'));
    expect(text(tester, 'API key'), '');
    expect(find.text('A key is saved. Type a new one to replace it.'), findsOneWidget);
    await tap(tester, find.text('Remove saved key'));
    expect(find.textContaining('A key is saved'), findsNothing);
    expect(find.textContaining('aistudio.google.com'), findsOneWidget);
  });

  testWidgets('on a phone the help below the dropdown is not cut off', (tester) async {
    await open(tester, Server(allowed: true, extra: [gemini]), Routes.aiModelEdit('g'), size: const Size(390, 844));
    await wait(tester);
    final help = tester.renderObject<RenderParagraph>(find.textContaining('for this key'));
    expect(help.didExceedMaxLines, isFalse);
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
