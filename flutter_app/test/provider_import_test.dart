import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/app.dart';
import 'package:nj_ui_studio/core/config/app_config.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/storage/tab_storage.dart';
import 'package:nj_ui_studio/core/widgets/common.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/services/provider_import.dart';

void main() {
  final blank = LlmProvider.blank(LlmKind.vllm);
  LlmProvider one(String text) => readProviders(text, blank).single;

  group('reads', () {
    test('plain JSON', () {
      final p = one('{"name": "Company Qwen", "base_url": "http://10.0.0.5:8000/v1", "model": "Qwen/Qwen4-35B", "api_key": "sk-1", "context_window": 65536, "vision": false}');
      expect((p.name, p.kind, p.baseUrl, p.model, p.apiKey), ('Company Qwen', LlmKind.vllm, 'http://10.0.0.5:8000/v1', 'Qwen/Qwen4-35B', 'sk-1'));
      expect((p.contextWindow, p.vision, p.maxOutputTokens), (65536, false, blank.maxOutputTokens));
    });

    test('plain YAML, with other spellings', () {
      final p = one('''
# our server
displayName: Company Qwen
provider: vllm
apiBase: http://10.0.0.5:8000/v1/
modelId: qwen4-35b
apiKey: sk-2
maxTokens: 4096
timeout: 300
temperature: 0.2
headers:
  X-Team: design
''');
      expect((p.name, p.baseUrl, p.model, p.apiKey), ('Company Qwen', 'http://10.0.0.5:8000/v1', 'qwen4-35b', 'sk-2'));
      expect((p.maxOutputTokens, p.timeoutSeconds, p.tempHtml), (4096, 300, 0.2));
      expect(p.extraHeaders, {'X-Team': 'design'});
    });

    test('an editor file with several models', () {
      final list = readProviders('''
models:
  - name: Qwen 4
    provider: openai
    model: qwen4-35b
    apiBase: http://10.0.0.5:8000/v1
  - name: DeepSeek
    provider: openai
    model: deepseek-v4.1
    apiBase: http://10.0.0.6:8000/v1
''', blank);
      expect([for (final p in list) '${p.name} ${p.model} ${p.baseUrl}'], ['Qwen 4 qwen4-35b http://10.0.0.5:8000/v1', 'DeepSeek deepseek-v4.1 http://10.0.0.6:8000/v1']);
    });

    test('a provider with a list of models under it', () {
      final list = readProviders(
          '{"provider": {"nj": {"name": "NJ", "npm": "@ai-sdk/openai-compatible", "options": {"baseURL": "http://10.0.0.5:8000/v1", "apiKey": "{env:NJ_KEY}"}, "models": {"qwen4": {"name": "Qwen 4", "limit": {"context": 131072, "output": 16384}}, "ds": {}}}}}', blank);
      expect([for (final p in list) (p.name, p.model, p.baseUrl)], [('Qwen 4', 'qwen4', 'http://10.0.0.5:8000/v1'), ('ds', 'ds', 'http://10.0.0.5:8000/v1')]);
      expect((list.first.contextWindow, list.first.maxOutputTokens), (131072, 16384));
      expect(list.first.apiKey, isNull); // a reference to a key, not a key
    });

    test('a LiteLLM model list', () {
      final p = one('model_list:\n  - model_name: qwen\n    litellm_params:\n      model: hosted_vllm/Qwen/Qwen4-35B\n      api_base: http://10.0.0.5:8000/v1\n      api_key: sk-3\n');
      expect((p.name, p.model, p.baseUrl, p.apiKey), ('qwen', 'Qwen/Qwen4-35B', 'http://10.0.0.5:8000/v1', 'sk-3'));
    });

    test('an address without http or /v1, and one that is the whole chat address', () {
      expect(one('{"url": "10.0.0.5:8000", "model": "q"}').baseUrl, 'http://10.0.0.5:8000/v1');
      expect(one('{"endpoint": "http://10.0.0.5/llm/v1/chat/completions", "model": "q"}').baseUrl, 'http://10.0.0.5/llm/v1');
      expect(one('{"url": "http://localhost:11434", "model": "q"}').kind, LlmKind.ollama);
    });

    test('text copied with a code fence', () => expect(one('```yaml\nbase_url: http://10.0.0.5:8000/v1\nmodel: q\n```').model, 'q'));

    test('its own saved form', () {
      final saved = blank.copyWith(baseUrl: 'http://10.0.0.5:8000/v1', model: 'q', apiKey: 'k', tempHtml: 0.3, reasoning: ReasoningEffort.high, authHeader: 'X-API-Key', authPrefix: '', chatPath: '/chat');
      expect(one(jsonEncode(saved.toJson())).toJson(), saved.toJson());
    });
  });

  group('explains', () {
    void says(String text, Matcher m) => expect(() => readProviders(text, blank), throwsA(isA<FormatException>().having((e) => e.message, 'message', m)));
    test('nothing pasted', () => says('  ', contains('Paste')));
    test('text that is neither', () => says('{"base_url": "http://x", ', contains('line 1')));
    test('no address or model', () => says('hello: world', contains('base_url')));
  });

  testWidgets('pasting fills the form, tests it, and saves everything pasted', (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sent = <String, Map<String, dynamic>>{};
    final server = MockClient((r) async {
      http.Response ok(Object b) => http.Response(jsonEncode(b), 200, headers: {'content-type': 'application/json'});
      final p = r.url.path;
      if (r.method == 'POST' && r.body.isNotEmpty) sent[p] = jsonDecode(r.body) as Map<String, dynamic>;
      if (p == '/api/auth/login') return ok({'access': 'a', 'refresh': 'r', 'user': {'id': 'u', 'name': 'U', 'email': 'u@example.com', 'role': 'super_admin', 'status': 'active'}});
      if (p == '/api/llm/test') return ok({'ok': true, 'message': 'It works', 'models': ['qwen4-35b'], 'model_found': true, 'at': '2026-01-01T00:00:00Z'});
      if (p == '/api/llm/providers') return ok(r.method == 'POST' ? {'id': 'm', ...sent[p]!} : {'providers': [], 'active_id': null});
      if (p == '/api/chats') return ok({'chats': []});
      if (p == '/api/projects') return ok({'projects': []});
      if (p == '/api/styles') return ok({'styles': []});
      return ok({});
    });
    final c = ProviderContainer(retry: (count, error) => null, overrides: [
      appConfigProvider.overrideWithValue(const AppConfig(apiBaseUrl: 'http://s', localMode: false)),
      httpClientProvider.overrideWithValue(server),
      tokenStoreProvider.overrideWithValue(TokenStore(MemoryTabStorage())),
    ]);
    addTearDown(c.dispose);
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.runAsync(() => c.read(sessionViewModelProvider.notifier).signIn(email: 'u@example.com', password: 'x', asAdmin: false));
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const StudioApp()));
    c.read(routerProvider).go(Routes.aiModelEdit('new'));
    await settle();
    await tester.tap(find.widgetWithText(StudioButton, 'Paste JSON or YAML'));
    await settle();
    final box = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(box, 'nonsense');
    await tester.tap(find.widgetWithText(StudioButton, 'Fill and test'));
    await settle();
    expect(find.textContaining('base_url'), findsWidgets); // says what is missing, stays open
    await tester.enterText(box, 'name: Company Qwen\nbase_url: http://10.0.0.5:8000/v1\nmodel: qwen4-35b\napi_key: sk-9\ncontext_window: 65536\nheaders: {X-Team: design}');
    await tester.tap(find.widgetWithText(StudioButton, 'Fill and test'));
    await settle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.widgetWithText(TextField, 'Company Qwen'), findsOneWidget);
    expect(find.widgetWithText(TextField, '65536'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'sk-9'), findsOneWidget);
    expect(sent['/api/llm/test'], containsPair('base_url', 'http://10.0.0.5:8000/v1'));
    expect(find.text('It works'), findsOneWidget);
    await tester.tap(find.widgetWithText(StudioButton, 'Save & use'));
    await settle();
    expect(sent['/api/llm/providers'], allOf(containsPair('api_key', 'sk-9'), containsPair('extra_headers', {'X-Team': 'design'}), containsPair('context_window', 65536)));
    expect(sent['/api/llm/active'], {'id': 'm'});
  });
}
