import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/app.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/network/api_client.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/widgets/common.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/http_admin_data_source.dart';
import 'package:nj_ui_studio/data/sources/http_studio_data_source.dart';
import 'package:nj_ui_studio/data/sources/llm_probe.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/services/file_drop.dart';
import 'package:nj_ui_studio/services/file_service.dart';
import 'package:nj_ui_studio/services/provider_import.dart';

import 'admin_views_test.dart' show pumpAdmin;
import 'http_admin_test.dart' show config;
import 'model_keys_test.dart' show choose, chosen, menus, offered, tap, wait;
import 'widget_test.dart' show settle;

/// A Studio server that knows one Qwen, and remembers what it was sent.
class Server {
  Server({this.allowed = false, this.extra = const [], this.role = 'super_admin', this.refuse, this.models = const ['gemini-4-carbon', 'gemini-3.8-flash'], this.google = const {'installed': true, 'busy': false, 'signed_in': false, 'error': '', 'projects': []}, this.afterSignIn});
  final String role;
  final String? refuse; // the model name it won't save
  List<String>? models; // of the key; null: the key is wrong
  Map<String, dynamic> google; // the Google Cloud sign-in of its computer
  final Map<String, dynamic>? afterSignIn;
  final listed = <Map<String, dynamic>>[]; // whose models were asked for
  bool allowed;
  final List<Map<String, dynamic>> extra;
  final sent = <(String, Map<String, dynamic>)>[];
  Map<String, dynamic> settings = {'signup_open': true, 'allowed_domains': <String>[], 'retention_days': 180};

  late final client = MockClient((r) async {
    http.Response ok(Object b) => http.Response(jsonEncode(b), 200, headers: {'content-type': 'application/json'});
    final p = r.url.path;
    if (p == '/api/llm/models') {
      listed.add(jsonDecode(r.body) as Map<String, dynamic>);
      return ok(models == null ? {'ok': false, 'message': 'Google Gemini refused the API key (400).', 'models': []} : {'ok': true, 'message': '', 'models': models});
    }
    if (r.method != 'GET' && p != '/api/auth/login') sent.add(('${r.method} $p', r.body.startsWith('{') ? jsonDecode(r.body) as Map<String, dynamic> : {}));
    if (p == '/api/auth/login') return ok({'access': 'a', 'refresh': 'r', 'user': {'id': 'boss', 'name': 'Boss', 'email': 'boss@example.com', 'role': role, 'status': 'active'}});
    if (p == '/api/llm/providers' && r.method == 'GET') {
      return ok({
        'providers': [{'id': 'm', 'name': 'Qwen', 'kind': 'vllm', 'base_url': 'http://10.0.0.5/v1', 'model': 'q'}, ...extra],
        'active_id': 'm',
        'outside_allowed': allowed,
      });
    }
    if (p.startsWith('/api/llm/providers')) {
      final b = jsonDecode(r.body) as Map<String, dynamic>;
      if (b['model'] == refuse) return http.Response(jsonEncode({'detail': 'No room'}), 422, headers: {'content-type': 'application/json'});
      return ok({...b, 'id': r.method == 'PATCH' ? p.split('/').last : 'new${sent.length}', 'has_api_key': true});
    }
    if (p == '/api/llm/google') {
      final now = google;
      if (google['busy'] == true) google = afterSignIn!; // the person finished on Google's page
      return ok(now);
    }
    if (p == '/api/llm/google/sign-in') {
      google = {...google, 'busy': true};
      return ok({'busy': true});
    }
    if (p == '/api/llm/test') return ok({'ok': true, 'message': 'Answered', 'models': ['gemini-4-carbon', 'gemini-3.8-flash'], 'model_found': true});
    if (p == '/api/admin/plans') return ok([{'id': 'p', 'is_default': true, 'monthly_generations': 100, 'daily_generations': 20, 'max_upload_mb': 25}]);
    if (p == '/api/admin/settings') {
      if (r.method == 'PUT') {
        settings = {...settings, ...jsonDecode(r.body) as Map<String, dynamic>};
        allowed = settings['outside_models'] == true;
      }
      return ok(settings);
    }
    if (p == '/api/chats') return ok({'chats': []});
    if (p == '/api/projects') return ok({'projects': []});
    if (p == '/api/styles') return ok({'styles': []});
    return ok({});
  });
}

Future<ProviderContainer> open(WidgetTester tester, Server s, String route, {Size size = const Size(1440, 1400), String? file}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final tokens = TokenStore();
  final api = ApiClient(config: config, tokens: tokens, client: s.client);
  final container = ProviderContainer(retry: (_, __) => null, overrides: [
    dataSourceProvider.overrideWithValue(HttpStudioDataSource(api, tokens)),
    adminDataSourceProvider.overrideWithValue(HttpAdminDataSource(api)),
    if (file != null) fileServiceProvider.overrideWithValue(OneFile(file)),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const StudioApp()));
  await settle(tester);
  await container.read(sessionViewModelProvider.notifier).signIn(email: 'boss@example.com', password: 'Test-Admin-Pass1!', asAdmin: route.startsWith(Routes.admin));
  await settle(tester);
  container.read(routerProvider).go(route);
  await settle(tester);
  return container;
}

/// A file chooser in which the person always picks this file.
class OneFile extends FileService {
  OneFile(this.text);
  final String text;
  @override
  Future<List<DroppedFile>> choose({PickKind kind = PickKind.any}) async => [DroppedFile(name: 'key.json', size: text.length, read: () async => utf8.encode(text))];
}

final account = jsonEncode({'type': 'service_account', 'project_id': 'nj-ui-123', 'private_key': 'made-up', 'client_email': 'canvas@nj-ui-123.iam.gserviceaccount.com'});
/// Long enough for the answer, short enough to still see the message about it.
Future<void> soon(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder field(String label) => find.widgetWithText(TextField, label);
Finder button(String label) => find.widgetWithText(StudioButton, label);
List<Map<String, dynamic>> saved(Server s) => [for (final (path, b) in s.sent) if (path.contains('/api/llm/providers')) b];

const services = ['Google Gemini', 'Anthropic Claude', 'OpenAI (Codex)'];
Finder chip(String label) => find.widgetWithText(ChoiceChip, label);

void main() {
  testWidgets('until an admin allows them they are not offered, and it says who can', (tester) async {
    await open(tester, Server(), Routes.aiModelEdit('new'));
    for (final s in services) {
      expect(chip(s), findsNothing);
    }
    expect(find.textContaining('A super admin can allow them in Admin → Settings'), findsOneWidget);
  });

  testWidgets('Gemini needs only a key: no address, and it says once who gets the files', (tester) async {
    final s = Server(allowed: true);
    await open(tester, s, Routes.aiModelEdit('new'));
    for (final x in services) {
      expect(chip(x), findsOneWidget);
    }
    await tester.tap(chip('Google Gemini'));
    await settle(tester);
    expect(find.widgetWithText(TextField, 'Base URL'), findsNothing);
    expect(find.text('Custom on-prem server'), findsOneWidget); // the chip, not the panel
    expect(find.text('HTML prototype'), findsNothing); // temperatures: these models refuse them
    expect(find.textContaining('are sent to Google'), findsOneWidget);
    expect(find.textContaining(RegExp('outside', caseSensitive: false)), findsNothing);
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Max output tokens')).controller!.text, '32000'); // what will be saved
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Context window')).controller!.text, '200000');

    await tester.tap(find.widgetWithText(StudioButton, 'Save'));
    await settle(tester);
    expect(find.text('Enter the API key'), findsOneWidget);
    expect(s.sent, isEmpty);

    await tester.enterText(find.widgetWithText(TextField, 'API key'), 'test-key');
    await wait(tester);
    await choose(tester, 'gemini-4-carbon');
    await tester.tap(find.widgetWithText(StudioButton, 'Save'));
    await settle(tester);
    final (path, body) = s.sent.single;
    expect((path, body['kind'], body['model'], body['api_key']), ('POST /api/llm/providers', 'gemini', 'gemini-4-carbon', 'test-key'));
  });

  testWidgets('on a phone the form fits too', (tester) async {
    await open(tester, Server(allowed: true), Routes.aiModelEdit('new'), size: const Size(390, 844));
    await tester.ensureVisible(chip('Anthropic Claude'));
    await settle(tester);
    await tester.tap(chip('Anthropic Claude'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('are sent to Anthropic'), findsOneWidget);
  });

  testWidgets('going back to a company server leaves nothing of the service behind', (tester) async {
    final s = Server(allowed: true);
    await open(tester, s, Routes.aiModelEdit('new'));
    await tester.tap(chip('OpenAI (Codex)'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'API key'), 'test-key');
    await tester.tap(chip('vLLM (NJ server)'));
    await settle(tester);
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'API key')).controller!.text, isEmpty);
    await tester.tap(find.widgetWithText(StudioButton, 'Test connection'));
    await settle(tester);
    final body = s.sent.single.$2;
    expect((body['kind'], body['model'], body['name']), ('vllm', '', 'Qwen on NJ server'));
    expect(body.containsKey('api_key'), isFalse);
  });

  testWidgets('the list and the chat don’t repeat where a model is', (tester) async {
    final s = Server(allowed: true, extra: [{'id': 'g', 'name': 'Company Gemini', 'kind': 'gemini', 'base_url': 'https://generativelanguage.googleapis.com/v1beta/openai', 'model': 'gemini-4-carbon', 'has_api_key': true}]);
    final c = await open(tester, s, Routes.aiModels);
    expect(find.text('Company Gemini'), findsOneWidget);
    expect(find.textContaining('outside', findRichText: true), findsNothing);
    c.read(routerProvider).go(Routes.newChat);
    await settle(tester);
    await tester.tap(find.text('q'));
    await settle(tester);
    expect(find.text('Company Gemini'), findsOneWidget);
    expect(find.textContaining('outside'), findsNothing);
    await tester.pump(const Duration(seconds: 10)); // the drawing on that page
  });

  group('the switch in Admin → Settings', () {
    testWidgets('asks first, then allows them', (tester) async {
      final s = Server();
      final c = await open(tester, s, Routes.adminSettings);
      final toggle = find.widgetWithText(SwitchListTile, 'Allow Gemini, Claude and OpenAI');
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await settle(tester);
      expect(find.textContaining('leave the company network'), findsWidgets);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await settle(tester);
      await tester.tap(find.text('Allow'));
      await settle(tester);
      await tester.tap(find.widgetWithText(StudioButton, 'Save settings'));
      await settle(tester);
      expect(s.settings['outside_models'], isTrue);
      c.read(routerProvider).go(Routes.aiModelEdit('new'));
      await settle(tester);
      expect(chip('Google Gemini'), findsOneWidget); // without a refresh of the page
    });

    testWidgets('is not there without a server', (tester) async {
      final (c, _) = await pumpAdmin(tester);
      c.read(routerProvider).go(Routes.adminSettings);
      await settle(tester);
      expect(find.text('Allow Gemini, Claude and OpenAI'), findsNothing);
    });

    test('other settings are saved without touching it', () async {
      final s = Server();
      final d = HttpAdminDataSource(ApiClient(config: config, tokens: TokenStore(), client: s.client));
      expect((await d.settings()).outsideModels, isFalse);
      await d.saveSettings((await d.settings()).copyWith(outsideModels: true));
      expect((await d.settings()).outsideModels, isTrue);
      expect(AppSettingsData.fromJson(const {}).outsideModels, isFalse);
    });
  });

  group('pasted settings', () {
    final blank = LlmProvider.blank(LlmKind.vllm);
    LlmProvider one(String text) => readProviders(text, blank).single;

    test('name the service, without an address', () {
      final g = one('provider: gemini\nmodel: gemini-3.8-flash\napi_key: test-key');
      expect((g.kind, g.model, g.apiKey, g.contextWindow), (LlmKind.gemini, 'gemini-3.8-flash', 'test-key', LlmProvider.blank(LlmKind.gemini).contextWindow));
      expect(one('{"provider": "anthropic", "model": "claude-opus-5-6", "api_key": "k"}').kind, LlmKind.claude);
      expect(one('{"provider": "openai", "model": "gpt-6.2-sol", "api_key": "k"}').kind, LlmKind.openAiCloud);
      expect(one('GEMINI_API_KEY: test-key\nprovider: google\nmodel: gemini-4-carbon').apiKey, 'test-key');
      for (final (name, kind) in [('GEMINI_API_KEY', LlmKind.gemini), ('GOOGLE_API_KEY', LlmKind.gemini), ('ANTHROPIC_API_KEY', LlmKind.claude), ('OPENAI_API_KEY', LlmKind.openAiCloud)]) {
        final p = one('$name: test-key'); // its models come from the key
        expect((p.kind, p.apiKey, p.model), (kind, 'test-key', ''));
      }
      expect(one('OPENAI_API_KEY: test-key\nbase_url: http://10.0.0.5:8000/v1\nmodel: q').kind.isOutside, isFalse);
    });

    test('the service’s own address counts too; a company address stays a company server', () {
      expect(one('base_url: https://api.openai.com/v1\nmodel: gpt-6.2-sol').kind, LlmKind.openAiCloud);
      expect(one('provider: openai\nbase_url: http://10.0.0.5:8000/v1\nmodel: qwen').kind, LlmKind.openAiCompatible);
      expect(one('provider: gemini\nbase_url: http://10.0.0.5:8000/v1\nmodel: gemini').kind, isNot(LlmKind.gemini));
    });
  });

  group('Gemini can be connected in three ways', () {
    testWidgets('with the service account file of Google Cloud', (tester) async {
      final s = Server(allowed: true);
      await open(tester, s, Routes.aiModelEdit('new'), file: account);
      await tester.tap(chip('Google Gemini'));
      await settle(tester);
      await tester.tap(find.text('Google Cloud file'));
      await settle(tester);
      expect(tester.widget<ChoiceChip>(chip('Google Gemini')).selected, isTrue); // still Gemini
      expect(field('API key'), findsNothing);
      await tester.tap(button('Save'));
      await settle(tester);
      expect(find.text('Choose the service account file'), findsOneWidget);
      await tester.tap(button('Choose file'));
      await settle(tester);
      expect(find.textContaining('canvas@nj-ui-123.iam.gserviceaccount.com'), findsOneWidget);
      expect(find.textContaining('made-up'), findsNothing); // the key itself is never shown
      await tester.enterText(field('Region'), 'asia-south1');
      await wait(tester);
      await choose(tester, 'gemini-3.8-flash');
      await tap(tester, button('Save'));
      await settle(tester);
      final b = saved(s).single;
      expect((b['kind'], b['google_sign_in'], b['location'], b['api_key']), ('geminiCloud', 'file', 'asia-south1', account));
    });

    testWidgets('another file is refused in plain words', (tester) async {
      await open(tester, Server(allowed: true), Routes.aiModelEdit('new'), file: '{"type": "authorized_user"}');
      await tester.tap(chip('Google Gemini'));
      await settle(tester);
      await tester.tap(find.text('Google Cloud file'));
      await settle(tester);
      await tester.tap(button('Choose file'));
      await settle(tester);
      expect(find.textContaining('isn’t a service account file'), findsOneWidget);
    });

    testWidgets('with the sign-in of the server’s computer, for an admin', (tester) async {
      final s = Server(allowed: true);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tester.tap(chip('Google Gemini'));
      await settle(tester);
      await tester.tap(find.text('Google sign-in'));
      await settle(tester);
      expect(button('Sign in with Google'), findsOneWidget);
      await tester.tap(button('Save'));
      await settle(tester);
      expect(find.text('Enter the Google Cloud project ID'), findsOneWidget);
      await tester.enterText(field('Project ID'), 'nj-ui-123');
      await wait(tester);
      await choose(tester, 'gemini-3.8-flash');
      await tap(tester, button('Save'));
      await settle(tester);
      final b = saved(s).single;
      expect((b['kind'], b['google_sign_in'], b['project'], b['location'], b['api_key']), ('geminiCloud', 'pc', 'nj-ui-123', 'global', ''));
    });

    testWidgets('both Google Cloud ways fit on a phone, and Gemini stays marked', (tester) async {
      await open(tester, Server(allowed: true), Routes.aiModelEdit('new'), size: const Size(390, 844), file: account);
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await settle(tester);
        await tester.tap(f);
        await settle(tester);
        expect(tester.takeException(), isNull);
      }

      await tap(chip('Google Gemini'));
      final marked = tester.widget<ChoiceChip>(chip('Google Gemini')).side;
      await tap(find.text('Google sign-in'));
      await tap(find.text('Google Cloud file'));
      await tap(button('Choose file'));
      expect(tester.widget<ChoiceChip>(chip('Google Gemini')).side, marked);
    });

    testWidgets('a user is not offered the sign-in of the server’s computer', (tester) async {
      await open(tester, Server(allowed: true, role: 'user'), Routes.aiModelEdit('new'));
      await tester.tap(chip('Google Gemini'));
      await settle(tester);
      expect(find.text('Google Cloud file'), findsOneWidget);
      expect(find.text('Google sign-in'), findsNothing);
    });

    test('a pasted service account file is understood', () {
      final p = readProviders(account, LlmProvider.blank(LlmKind.vllm)).single;
      expect((p.kind.name, p.apiKey, p.toJson()['google_sign_in']), ('geminiCloud', account, 'file'));
      final v = readProviders('provider: vertex_ai\nmodel: gemini-3.8-flash\nvertex_project: nj-ui-123\nvertex_location: asia-south1', LlmProvider.blank(LlmKind.vllm)).single.toJson();
      expect((v['kind'], v['project'], v['location'], v['google_sign_in']), ('geminiCloud', 'nj-ui-123', 'asia-south1', 'pc'));
    });
  });

  group('several models at once', () {
    testWidgets('chosen from the list of the service, saved with the same key', (tester) async {
      final s = Server(allowed: true);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tester.tap(chip('Google Gemini'));
      await settle(tester);
      await tester.enterText(field('API key'), 'test-key');
      await tester.tap(button('Test connection'));
      await settle(tester);
      expect(find.text('Add another model'), findsNothing); // first one
      await choose(tester, 'gemini-4-carbon');
      await tap(tester, find.text('Add another model'));
      expect(offered(tester, 1), 'gemini-3.8-flash'); // what is left
      await choose(tester, 'gemini-3.8-flash', 1);
      expect((chosen(tester), chosen(tester, 1)), ('gemini-4-carbon', 'gemini-3.8-flash'));
      expect(find.textContaining('Saves 2 models'), findsOneWidget);
      expect(find.text('Add another model'), findsNothing); // none is left
      await tester.tap(button('Save & use'));
      await settle(tester);
      expect([for (final b in saved(s)) (b['name'], b['model'], b['api_key'])], [('gemini-4-carbon', 'gemini-4-carbon', 'test-key'), ('gemini-3.8-flash', 'gemini-3.8-flash', 'test-key')]);
      expect(s.sent.last.$1, 'POST /api/llm/active');
      expect(s.sent.last.$2, {'id': 'new2'}); // the first one is in use (the test was request 1)
    });

    testWidgets('one of them can be taken out again', (tester) async {
      final s = Server(allowed: true, models: ['a1', 'b1', 'c1']);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tap(tester, chip('Google Gemini'));
      await tester.enterText(field('API key'), 'test-key');
      await wait(tester);
      await choose(tester, 'a1');
      await tap(tester, find.text('Add another model'));
      await choose(tester, 'b1', 1);
      await tap(tester, find.byTooltip('Take a1 out'));
      expect((menus().evaluate().length, chosen(tester)), (1, 'b1'));
      await tap(tester, button('Save'));
      expect([for (final b in saved(s)) b['model']], ['b1']);
    });

    testWidgets('typed with commas works for a company server too; the test asks the first', (tester) async {
      final s = Server();
      await open(tester, s, Routes.aiModelEdit('new'));
      await tester.enterText(field('Base URL'), 'http://10.0.0.5:8000/v1');
      await tester.enterText(field('Display name'), 'NJ');
      await tester.enterText(field('Model name'), 'qwen4-35b, deepseek-v4.1,');
      await tester.tap(button('Test connection'));
      await settle(tester);
      expect(s.sent.single.$2['model'], 'qwen4-35b');
      await tester.tap(button('Save'));
      await settle(tester);
      expect([for (final b in saved(s)) (b['name'], b['model'])], [('NJ · qwen4-35b', 'qwen4-35b'), ('NJ · deepseek-v4.1', 'deepseek-v4.1')]);
    });

    testWidgets('added to a saved model, they use its key', (tester) async {
      final s = Server(allowed: true, extra: [{'id': 'g', 'name': 'Company Gemini', 'kind': 'gemini', 'base_url': 'https://generativelanguage.googleapis.com/v1beta/openai', 'model': 'gemini-4-carbon', 'has_api_key': true, 'max_output_tokens': 32000, 'context_window': 200000}]);
      await open(tester, s, Routes.aiModelEdit('g'));
      await tap(tester, find.text('Type the name instead'));
      await tester.enterText(field('Model name'), 'gemini-4-carbon, gemini-3.8-flash');
      await tester.tap(button('Save'));
      await settle(tester);
      expect([for (final (path, b) in s.sent) (path, b['name'], b['copy_key_from'])], [('PATCH /api/llm/providers/g', 'Company Gemini', null), ('POST /api/llm/providers', 'Company Gemini · gemini-3.8-flash', 'g')]);
    });

    testWidgets('when one can’t be saved, only what is left stays in the form', (tester) async {
      final s = Server(refuse: 'b');
      await open(tester, s, Routes.aiModelEdit('new'));
      await tester.enterText(field('Base URL'), 'http://10.0.0.5:8000/v1');
      await tester.enterText(field('Model name'), 'a, b, c');
      await tester.tap(button('Save'));
      await soon(tester);
      expect(find.textContaining('Added 1 of 3 models. No room'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'b, c'), findsOneWidget);
    });

    testWidgets('pasted: all of them can be added in one go', (tester) async {
      final s = Server(allowed: true);
      await open(tester, s, Routes.aiModelEdit('new'));
      await tester.tap(button('Paste JSON or YAML'));
      await settle(tester);
      final box = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      const text = 'models:\n  - {name: Qwen A, base_url: "http://10.0.0.5:8000/v1", model: qwen4-35b}\n  - {name: Fast Gemini, provider: gemini, model: gemini-3.8-flash';
      await tester.enterText(box, '$text}');
      await tester.tap(button('Fill and test'));
      await settle(tester);
      await tester.tap(button('Add all 2'));
      await settle(tester);
      expect(find.textContaining('Fast Gemini: Enter the API key'), findsOneWidget); // nothing is saved half
      expect(saved(s), isEmpty);
      await tester.enterText(box, '$text, api_key: test-key}');
      await tester.tap(button('Fill and test'));
      await settle(tester);
      await tester.tap(button('Add all 2'));
      await soon(tester);
      expect([for (final b in saved(s)) (b['name'], b['kind'], b['api_key'])], [('Qwen A', 'vllm', null), ('Fast Gemini', 'gemini', 'test-key')]);
      expect(find.text('Added 2 models'), findsOneWidget);
      expect(find.text('AI model providers'), findsOneWidget);
    });
  });

  test('without a server they are never called', () async {
    final client = MockClient((_) async => fail('the outside address was called'));
    for (final k in [LlmKind.gemini, LlmKind.claude, LlmKind.openAiCloud]) {
      expect((await LlmProbe(client).test(LlmProvider.blank(k).copyWith(apiKey: 'k'))).message, outsideAddress);
    }
  });
}
