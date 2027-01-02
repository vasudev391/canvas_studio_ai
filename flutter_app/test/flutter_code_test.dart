import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/config/app_config.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';
import 'package:nj_ui_studio/core/storage/tab_storage.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/features/ai_model/view_model/ai_model_view_model.dart';
import 'package:nj_ui_studio/features/settings/view_model/settings_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view_model/flutter_code_view_model.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/services/flutter_code.dart';

import 'hardening_test.dart' show Server, chatOf, settle, show;
import 'retry_drop_logout_test.dart' show local;

const code = '''import 'package:flutter/material.dart';

class LoanScreen extends StatelessWidget {
  const LoanScreen({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('Loan')));
}

void main() => runApp(const MaterialApp(home: LoanScreen()));''';

/// Signed in at [s], with the browser's lasting storage in [storage].
Future<ProviderContainer> onlineWith(Server s, TabStorage storage) async {
  final c = ProviderContainer(retry: (count, error) => null, overrides: [
    appConfigProvider.overrideWithValue(const AppConfig(apiBaseUrl: 'http://s', localMode: false)),
    httpClientProvider.overrideWithValue(s.client),
    tokenStoreProvider.overrideWithValue(TokenStore(MemoryTabStorage())),
    deviceStorageProvider.overrideWithValue(storage),
  ]);
  addTearDown(c.dispose);
  await c.read(sessionViewModelProvider.notifier).signIn(email: 'cat@example.com', password: 'x');
  await c.read(chatsViewModelProvider.future);
  return c;
}

void main() {
  group('Code tab in Flutter', () {
    Future<(Server, List<Map<String, dynamic>>)> server({int status = 200}) async {
      final asked = <Map<String, dynamic>>[];
      final s = Server()
        ..first = (r) async {
          if (!r.url.path.endsWith('/flutter-code')) return null;
          asked.add(jsonDecode(r.body) as Map<String, dynamic>);
          return status == 200
              ? (200, {'revision': 'C', 'code': '$code\n', 'file_name': 'loan_chat_rev_c.dart', 'model': 'q', 'seconds': 12.0})
              : (status, {'detail': 'The AI didn’t send Flutter code. Try again, or choose another model.'});
        };
      return (s, asked);
    }

    testWidgets('makes the code of the screen on the canvas, shows it, and keeps HTML one tap away', (tester) async {
      final (s, asked) = await server();
      final c = await show(tester, s, Routes.chat('c0'));
      await tester.tap(find.text('Code'));
      await settle(tester);
      expect(find.text('loan_chat_rev_C.html'), findsOneWidget); // HTML first, as before
      await tester.tap(find.text('Flutter'));
      await settle(tester);
      expect(find.text('Flutter code of REV C'), findsOneWidget);
      await tester.tap(find.byKey(const Key('make-flutter')));
      await settle(tester);
      expect(asked, [{'provider_id': 'm', 'revision': 'C'}]);
      expect(find.text('loan_chat_rev_c.dart'), findsOneWidget);
      expect(find.textContaining('class LoanScreen'), findsOneWidget);
      expect(find.textContaining('the preview shows the HTML'), findsOneWidget);
      // The chat has no new screen or message.
      expect(chatOf(c).revisions, hasLength(3));
      expect(chatOf(c).messages.where((m) => m.text.contains('import')), isEmpty);
      // The choice is kept, and the code too: back to HTML and again to Flutter.
      expect(c.read(settingsViewModelProvider).codeLanguage, CodeLanguage.flutter);
      await tester.tap(find.text('HTML'));
      await settle(tester);
      expect(find.text('loan_chat_rev_C.html'), findsOneWidget);
      await tester.tap(find.text('Flutter'));
      await settle(tester);
      expect(find.text('loan_chat_rev_c.dart'), findsOneWidget);
      expect(asked, hasLength(1));
    });

    testWidgets('says why when no code came, and offers to try again', (tester) async {
      final (s, asked) = await server(status: 502);
      await show(tester, s, Routes.chat('c0'));
      await tester.tap(find.text('Code'));
      await settle(tester);
      await tester.tap(find.text('Flutter'));
      await settle(tester);
      await tester.tap(find.byKey(const Key('make-flutter')));
      await settle(tester);
      expect(find.textContaining('didn’t send Flutter code'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(asked, hasLength(1));
    });

    test('is kept in the browser after a refresh, but not for another screen of the same name', () async {
      final (s, _) = await server();
      final storage = MemoryTabStorage();
      final first = await onlineWith(s, storage);
      final rev = chatOf(first).revisions.last;
      expect(await first.read(flutterCodeViewModelProvider('c0').notifier).make(rev), isTrue);
            final again = await onlineWith(s, storage);
      final vm = again.read(flutterCodeViewModelProvider('c0').notifier);
      expect(vm.codeOf(rev)?.fileName, 'loan_chat_rev_c.dart');
      final other = Revision(id: rev.id, note: '', time: rev.time, html: '<p>another screen</p>');
      expect(vm.codeOf(other), isNull);
    });
  });

  test('in the browser-only mode the model is asked directly, and a cut-off answer goes on', () async {
    final lines = code.split('\n');
    final (c, asked) = await local(['Here it is.\n```dart\n${lines.take(5).join('\n')}\n', '${lines.skip(3).join('\n')}\n```']); // says two lines again
    final llm = (await c.read(aiModelsViewModelProvider.future)).active!;
    final chat = Chat(id: 'x', title: 'Loan chat', projectId: null, input: InputKind.prompt, updated: DateTime(2027), messages: const [], revisions: [Revision(id: 'A', note: '', time: DateTime(2027), html: '<html><body><h1>Loan</h1></body></html>')]);
    final made = await c.read(dataSourceProvider).flutterCode(chat: chat, revision: chat.revisions.single, provider: llm);
    expect(made.fileName, 'loan_chat_rev_a.dart');
    expect(made.code, '$code\n');
    expect(asked, hasLength(2));
    expect(asked.first, contains('<h1>Loan</h1>'));
    expect(asked.first, contains(FlutterCodePrompt.ask));
  });

  group('reading the answer', () {
    test('finds the Dart file, with or without a code block', () {
      expect(extractDart('Sure.\n```dart\n$code\n```'), '$code\n');
      expect(extractDart(code), '$code\n');
      expect(extractDart('```html\n<html></html>\n```'), isNull);
      expect(extractDart('```json\n{"a": 1}\n```'), isNull);
    });

    test('knows a cut-off answer, and joins the next part without repeats', () {
      expect(dartCutOff('```dart\n${code.substring(0, 80)}'), isTrue);
      expect(dartCutOff('```dart\n$code\n```'), isFalse);
      final lines = code.split('\n');
      final joined = joinParts('```dart\n${lines.take(5).join('\n')}\n', '${lines.skip(3).join('\n')}\n```');
      expect(extractDart(joined), '$code\n');
    });

    test('long pages lose their pictures first', () {
      final svg = "<svg viewBox='0 0 24 24'><path d='${'M1 1 ' * 500}'/></svg>";
      expect(pageForModel('<html><body><h1>Hi</h1>$svg</body></html>', 200), (page: '<html><body><h1>Hi</h1><svg/></body></html>', cut: false));
      expect(pageForModel('<p>${'word ' * 100}</p>', 50).cut, isTrue);
    });

    test('file names are what Dart wants', () {
      expect(dartFileName('Sales Dashboard!', 'B'), 'sales_dashboard_rev_b.dart');
      expect(dartFileName('', 'R27'), 'screen_rev_r27.dart');
    });
  });
}
