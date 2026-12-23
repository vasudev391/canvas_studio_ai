import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/core/config/dev_accounts.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/llm_probe.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';
import 'package:nj_ui_studio/data/sources/local_studio_data_source.dart';
import 'package:nj_ui_studio/features/ai_model/view_model/ai_model_view_model.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';
import 'package:nj_ui_studio/services/document_reader.dart';
import 'package:nj_ui_studio/services/llm_client.dart';

/// A fake OpenAI-compatible server: lists one model and streams an answer.
MockClient fakeModelServer({List<Map<String, dynamic>>? captured}) => MockClient((req) async {
      if (req.url.path.endsWith('/models')) {
        return http.Response(jsonEncode({'data': [{'id': 'qwen3.8-27b'}]}), 200);
      }
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      captured?.add(body);
      final planning = jsonEncode(body['messages']).contains('Do not design yet');
      final answer = planning ? '{"kind": "ui", "summary": "A login screen.", "questions": []}' : 'Here is a login screen.\n```html\n<!DOCTYPE html><html><body><h1>Login</h1></body></html>\n```';
      final sse = StringBuffer();
      for (final part in [answer.substring(0, 20), answer.substring(20)]) {
        sse.writeln('data: ${jsonEncode({'choices': [{'delta': {'content': part}}]})}');
        sse.writeln();
      }
      sse.writeln('data: [DONE]');
      return http.Response(sse.toString(), 200, headers: {'content-type': 'text/event-stream'});
    });

const testAccounts = DevAccounts(adminPassword: 'Test-Admin-Pass1!', userPassword: 'Test-User-Pass1!');

/// Dependency injection in tests: memory storage + the fake model server,
/// signed in as the default user.
Future<ProviderContainer> makeContainer({List<Map<String, dynamic>>? captured}) async {
  final client = fakeModelServer(captured: captured);
  final kv = MemoryStore();
  final container = ProviderContainer(overrides: [
    dataSourceProvider.overrideWithValue(
      LocalStudioDataSource(llm: LlmClient(client), probe: LlmProbe(client), store: kv, accounts: LocalAdminStore(kv, seed: testAccounts)),
    ),
  ]);
  await container.read(sessionViewModelProvider.notifier).signIn(email: 'catdeo@gmail.com', password: 'Test-User-Pass1!');
  return container;
}

/// Pumps for a few seconds (a focused text field's blinking cursor would
/// keep pumpAndSettle waiting forever).
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

const qwen = LlmProvider(id: '', name: 'Qwen', kind: LlmKind.vllm, baseUrl: 'http://10.0.0.5:8000/v1', model: 'qwen3.8-27b');

void main() {
  test('starts empty: no sample chats, projects or models', () async {
    final container = await makeContainer();
    addTearDown(container.dispose);
    expect(await container.read(chatsViewModelProvider.future), isEmpty);
    expect((await container.read(aiModelsViewModelProvider.future)).providers, isEmpty);
  });

  test('sending a prompt with a document streams from the model and saves a revision', () async {
    final captured = <Map<String, dynamic>>[];
    final container = await makeContainer(captured: captured);
    addTearDown(container.dispose);
    await container.read(aiModelsViewModelProvider.notifier).save(qwen, makeActive: true);
    final chat = await container.read(chatsViewModelProvider.notifier).create(prompt: 'Login screen', input: InputKind.prompt);

    final doc = DocumentReader.read(id: 'd1', name: 'brd.txt', bytes: Uint8List.fromList(utf8.encode('Users sign in with mobile number and OTP.')));
    final ws = container.read(workspaceViewModelProvider(chat.id).notifier)..addAttachments([doc]);
    await ws.send('Create the login screen');
    expect(container.read(chatByIdProvider(chat.id))!.revisions, isEmpty); // asks first
    await ws.send('yes');

    final after = container.read(chatByIdProvider(chat.id))!;
    expect(after.revisions, hasLength(1));
    expect(after.revisions.single.html, contains('<h1>Login</h1>'));
    expect(after.messages.last.text, 'Here is a login screen.');
    expect(after.messages.first.attachments.single.name, 'brd.txt');
    // The document text and the model name went to the server.
    expect(captured, hasLength(2)); // the plan, then the build
    expect(captured.last['model'], 'qwen3.8-27b');
    expect(jsonEncode(captured.last['messages']), contains('mobile number and OTP'));
    // And it was saved on the device.
    final reloaded = await container.read(dataSourceProvider).chats();
    expect(reloaded.single.revisions.single.id, 'A');
  });

  test('reads text from Word files', () {
    final archive = Archive();
    final xml = utf8.encode('<w:document><w:body><w:p><w:r><w:t>Fund details screen</w:t></w:r></w:p><w:p><w:r><w:t>Show NAV</w:t></w:r></w:p></w:body></w:document>');
    archive.addFile(ArchiveFile('word/document.xml', xml.length, xml));
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
    final a = DocumentReader.read(id: 'x', name: 'srs.docx', bytes: bytes);
    expect(a.kind, AttachmentKind.document);
    expect(a.text, contains('Fund details screen'));
    expect(a.text, contains('Show NAV'));
  });

  test('a custom on-prem provider can be added, tested and made active', () async {
    final container = await makeContainer();
    addTearDown(container.dispose);
    await container.read(aiModelsViewModelProvider.future);
    final sub = container.listen(llmEditorViewModelProvider('new'), (_, __) {});
    addTearDown(sub.close);
    final editor = container.read(llmEditorViewModelProvider('new').notifier);

    editor.setKind(LlmKind.openAiCompatible);
    expect(await editor.save(), isFalse); // blank form refused

    editor.edit((p) => p.copyWith(name: 'Gateway', baseUrl: 'http://10.1.2.3:9000/v1', model: 'qwen3.8-27b', apiKey: 'secret', authHeader: 'X-API-Key', authPrefix: ''));
    await editor.test();
    expect(container.read(llmEditorViewModelProvider('new')).test!.modelFound, isTrue);
    expect(await editor.save(makeActive: true), isTrue);

    final active = container.read(activeLlmProvider)!;
    expect(active.name, 'Gateway');
    expect(active.hasApiKey, isTrue);
    expect(active.apiKey, isNull); // never comes back
  });

  test('over the daily limit: no model call, the chat says why', () async {
    final captured = <Map<String, dynamic>>[];
    final container = await makeContainer(captured: captured);
    addTearDown(container.dispose);
    await container.read(aiModelsViewModelProvider.notifier).save(qwen, makeActive: true);
    final source = container.read(dataSourceProvider) as LocalStudioDataSource;
    final me = (await source.restoreSession())!;
    for (var i = 0; i < 20; i++) {
      await source.accounts.recordUsage(me.id, kind: 'generate', model: 'qwen', success: true);
    }
    final chat = await container.read(chatsViewModelProvider.notifier).create(prompt: 'Login', input: InputKind.prompt);
    await container.read(workspaceViewModelProvider(chat.id).notifier).send('Create the login screen');

    expect(captured, isEmpty);
    final last = container.read(chatByIdProvider(chat.id))!.messages.last;
    expect(last.text, "You've used 20 of 20 generations today. Ask an admin for more.");
    expect(last.error, isTrue);
  });

  test('the usage meter counts a generation', () async {
    final container = await makeContainer();
    addTearDown(container.dispose);
    await container.read(aiModelsViewModelProvider.notifier).save(qwen, makeActive: true);
    final chat = await container.read(chatsViewModelProvider.notifier).create(prompt: 'Login', input: InputKind.prompt);
    final ws = container.read(workspaceViewModelProvider(chat.id).notifier);
    await ws.send('Create the login screen');
    await ws.send('yes');
    final sub = container.listen(myUsageProvider, (_, __) {}); // keeps the autoDispose provider alive
    addTearDown(sub.close);
    final usage = await container.read(myUsageProvider.future);
    expect(usage!.meter, '1 / 100 this month · 1 / 20 today');
  });
}
