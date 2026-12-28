import 'dart:convert';
import 'dart:typed_data';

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
import 'package:nj_ui_studio/services/intake.dart';
import 'package:nj_ui_studio/services/llm_client.dart';
import 'package:nj_ui_studio/services/prompts.dart';

const accounts = DevAccounts(adminPassword: 'Test-Admin-Pass1!', userPassword: 'Test-User-Pass1!');

const planJson = {
  'summary': 'A loan-against-funds form for partners.',
  'from_images': 'Blue header, amount card, tenure chips.',
  'screens': [
    {'name': 'Loan form', 'purpose': 'Pick amount and tenure'},
  ],
  'approach': 'Single scrolling form with a sticky Continue button.',
  'questions': [
    {'question': 'Which platform first?', 'options': ['Mobile', 'Web']},
    {'question': 'Show EMI live?', 'options': ['Yes', 'No']},
  ],
};

/// A model server that answers a plan request with [plan] and a build
/// request with an HTML screen. Every request body goes into [sent].
const builtAnswer = 'Built it.\n```html\n<!DOCTYPE html><html><body><h1>Loan</h1></body></html>\n```';

MockClient modelServer(List<Map<String, dynamic>> sent, {Object plan = planJson, List<String>? builds}) => MockClient((req) async {
      if (req.url.path.endsWith('/models')) return http.Response(jsonEncode({'data': [{'id': 'qwen-vl'}]}), 200);
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      sent.add(body);
      final planning = jsonEncode(body['messages']).contains('Do not design yet');
      final answer = planning ? (plan is String ? plan : jsonEncode(plan)) : (builds == null || builds.isEmpty ? builtAnswer : builds.removeAt(0));
      final sse = 'data: ${jsonEncode({'choices': [{'delta': {'content': answer}}]})}\n\ndata: [DONE]\n';
      return http.Response(sse, 200, headers: {'content-type': 'text/event-stream'});
    });

Future<ProviderContainer> make(List<Map<String, dynamic>> sent, {Object plan = planJson, List<String>? builds, DevModel model = const DevModel(apiUrl: 'http://10.0.0.5:8000/v1/', model: 'qwen-vl', apiKey: 'sk-env')}) async {
  final client = modelServer(sent, plan: plan, builds: builds);
  final kv = MemoryStore();
  final c = ProviderContainer(overrides: [
    dataSourceProvider.overrideWithValue(
      LocalStudioDataSource(llm: LlmClient(client), probe: LlmProbe(client), store: kv, accounts: LocalAdminStore(kv, seed: accounts), envModel: model),
    ),
  ]);
  await c.read(sessionViewModelProvider.notifier).signIn(email: 'catdeo@gmail.com', password: 'Test-User-Pass1!');
  return c;
}

final png = Attachment(id: 'i1', name: 'screen.png', mime: 'image/png', size: 4, bytes: Uint8List.fromList([137, 80, 78, 71]));

void main() {
  test('the env-file model is saved, active, reads images and keeps its key private', () async {
    final c = await make([]);
    addTearDown(c.dispose);
    final s = await c.read(aiModelsViewModelProvider.future);
    final m = s.providers.single;
    expect(m.id, DevModel.id);
    expect(s.activeId, DevModel.id);
    expect((m.name, m.kind, m.baseUrl, m.model), ('Qwen on NJ server', LlmKind.vllm, 'http://10.0.0.5:8000/v1', 'qwen-vl'));
    expect(m.vision, isTrue);
    expect(m.hasApiKey, isTrue);
    expect(m.apiKey, isNull);
  });

  test('new models read images by default', () {
    expect(LlmProvider.blank(LlmKind.ollama).vision, isTrue);
  });

  test('first request gets a plan and nothing is built until approved', () async {
    final sent = <Map<String, dynamic>>[];
    final c = await make(sent);
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
    final ws = c.read(workspaceViewModelProvider(chat.id).notifier)..addAttachments([png]);
    await ws.send('Build the loan screen');

    var now = c.read(chatByIdProvider(chat.id))!;
    expect(now.revisions, isEmpty);
    final plan = now.messages.last.plan!;
    expect(plan.waiting, isTrue);
    expect(plan.questions.first.options, ['Mobile', 'Web']);
    expect(jsonEncode(sent.single['messages']), contains('image_url')); // the model saw the screenshot

    await ws.approve(now.messages.length - 1, ['Mobile', '']);
    now = c.read(chatByIdProvider(chat.id))!;
    expect(now.revisions.single.html, contains('<h1>Loan</h1>'));
    expect(now.messages.firstWhere((m) => m.plan != null).plan!.status, PlanStatus.approved);
    final build = jsonEncode(sent.last['messages']);
    expect(build, contains('Build the loan screen'));
    expect(build, contains('Which platform first? → Mobile'));
    expect(build, isNot(contains('Show EMI live? →'))); // unanswered
    expect(build, contains('image_url')); // the screenshot went with the build too
  });

  test('a small follow-up edit builds straight away', () async {
    final sent = <Map<String, dynamic>>[];
    final c = await make(sent);
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
    final ws = c.read(workspaceViewModelProvider(chat.id).notifier);
    await ws.send('Build the loan screen');
    await ws.approve(c.read(chatByIdProvider(chat.id))!.messages.length - 1, const []);
    await ws.send('Make the button green');
    expect(c.read(chatByIdProvider(chat.id))!.revisions, hasLength(2));
    expect(jsonEncode(sent.last['messages']), isNot(contains('Do not design yet')));
  });

  test('hello world gets an answer; no model call, no screen', () async {
    final sent = <Map<String, dynamic>>[];
    final c = await make(sent);
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'hello world', input: InputKind.prompt);
    await c.read(workspaceViewModelProvider(chat.id).notifier).send('hello world');
    final now = c.read(chatByIdProvider(chat.id))!;
    expect(sent, isEmpty);
    expect(now.revisions, isEmpty);
    expect((now.messages.last.text, now.messages.last.plan, now.messages.last.error), (smallTalkReply('hello world'), null, false));
  });

  test('the model can ask instead of planning', () async {
    final c = await make([], plan: {'kind': 'unclear', 'reply': 'Is this for partners or clients?'});
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'x', input: InputKind.prompt);
    await c.read(workspaceViewModelProvider(chat.id).notifier).send('Make it for my company');
    final last = c.read(chatByIdProvider(chat.id))!.messages.last;
    expect((last.text, last.plan), ('Is this for partners or clients?', null));
  });

  test('typing yes builds with the picked answers, the first request and its files', () async {
    final sent = <Map<String, dynamic>>[];
    final c = await make(sent);
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
    final ws = c.read(workspaceViewModelProvider(chat.id).notifier)..addAttachments([png]);
    await ws.send('Build the loan screen');
    await ws.send('Add an EMI table'); // changes the plan, builds nothing
    var now = c.read(chatByIdProvider(chat.id))!;
    expect(now.revisions, isEmpty);
    expect(jsonEncode(sent.last['messages']), allOf(contains('Build the loan screen'), contains('Your last plan'), contains('image_url')));
    ws.draftAnswers(now.messages.length - 1, ['Web', '']);
    await ws.send('Yes, go ahead!');
    now = c.read(chatByIdProvider(chat.id))!;
    expect(now.revisions, hasLength(1));
    expect(jsonEncode(sent.last['messages']), allOf(contains('Which platform first? → Web'), contains('Build the loan screen'), contains('Add an EMI table'), contains('image_url')));
  });

  test('small talk after a plan keeps it open for a yes, and the model sees both sides', () async {
    final sent = <Map<String, dynamic>>[];
    final c = await make(sent);
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
    final ws = c.read(workspaceViewModelProvider(chat.id).notifier);
    await ws.send('Build the loan screen');
    await ws.send('thanks');
    expect(c.read(chatByIdProvider(chat.id))!.messages.last.text, contains('Say “start” to build it'));
    expect(sent, hasLength(1));
    await ws.send('yes');
    expect(c.read(chatByIdProvider(chat.id))!.revisions, hasLength(1));

    const said = [
      ChatMessage(sender: Sender.user, text: 'hello'),
      ChatMessage(sender: Sender.ai, text: 'Hello!'),
      ChatMessage(sender: Sender.user, text: 'I have a fund app'),
      ChatMessage(sender: Sender.ai, text: 'Which screen?'),
    ];
    expect(openRequest(said).talk, ['User: I have a fund app', 'You: Which screen?']);
    expect(planToConfirm(said), -1);
  });

  test('a cut-off answer says so, and the plan can be approved again', () async {
    const cut = 'Built it.\n```html\n<!DOCTYPE html>\n<html><head><style>body { color: #1';
    final c = await make([], builds: [cut, builtAnswer, cut]);
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
    final ws = c.read(workspaceViewModelProvider(chat.id).notifier);
    Chat now() => c.read(chatByIdProvider(chat.id))!;
    await ws.send('Build the loan screen');
    await ws.send('yes');
    expect((now().messages.last.error, now().revisions.length), (true, 0));
    expect(now().messages.last.text, allOf(contains(cutOffMessage), isNot(contains('<html'))));
    await ws.send('yes');
    expect(now().revisions, hasLength(1));
    await ws.send('Make the button green');
    expect((now().messages.last.error, now().revisions.length), (true, 1));

    expect(isCutOff('Which button do you mean?'), isFalse);
    expect(isCutOff(builtAnswer), isFalse);
    expect(isCutOff('```html\n<!DOCTYPE html><html><body></body></html>'), isFalse); // only the fence is missing
  });

  test('only a plain yes counts as a yes', () {
    for (final t in ['yes', 'Yes!', 'ok go ahead', 'I am ready, build it', 'Let’s start']) {
      expect(isYes(t), isTrue, reason: t);
    }
    for (final t in ['yes but make it blue', 'not ready', 'no', 'build the login screen', '', 'hello']) {
      expect(isYes(t), isFalse, reason: t);
    }
    expect(isSmallTalk('login'), isFalse);
    expect(isSmallTalk('लॉगिन स्क्रीन'), isFalse);
    expect(isSmallTalk('???'), isTrue);
  });

  test('two chats can work at the same time', () async {
    final c = await make([]);
    addTearDown(c.dispose);
    final chats = c.read(chatsViewModelProvider.notifier);
    final a = await chats.create(prompt: 'A', input: InputKind.prompt), b = await chats.create(prompt: 'B', input: InputKind.prompt);
    await Future.wait([for (final x in [a, b]) c.read(workspaceViewModelProvider(x.id).notifier).send('Loan screen ${x.id}')]);
    for (final x in [a, b]) {
      expect(c.read(chatByIdProvider(x.id))!.messages.last.plan, isNotNull);
    }
  });

  test('a plan that isn’t JSON says so and can be retried', () async {
    final c = await make([], plan: 'Sure, here is my plan in words.');
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
    await c.read(workspaceViewModelProvider(chat.id).notifier).send('Build the loan screen');
    final last = c.read(chatByIdProvider(chat.id))!.messages.last;
    expect(last.error, isTrue);
    expect(last.text, contains('The model didn’t send a plan'));
  });

  test('picked answers go with the next message, once', () async {
    final sent = <Map<String, dynamic>>[];
    final c = await make(sent, plan: {...planJson, 'assumptions': ['Mobile first', 'Sample data']});
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
    final ws = c.read(workspaceViewModelProvider(chat.id).notifier);
    List<ChatMessage> messages() => c.read(chatByIdProvider(chat.id))!.messages;
    await ws.send('Build the loan screen');
    ws.draftAnswers(messages().length - 1, ['Mobile', '']);
    await ws.send('thanks');
    expect(messages().where((m) => m.text.contains('My answers so far')), isEmpty);
    await ws.send('add a search box');
    expect(messages()[messages().length - 2].text, 'add a search box\n\nMy answers so far:\n• Which platform first? Mobile');
    expect(jsonEncode(sent.last['messages']), contains('Which platform first? Mobile'));
    await ws.send('and a filter');
    expect(messages()[messages().length - 2].text, 'and a filter');
  });

  test('assumptions stay with the plan; old plans keep all their questions', () async {
    final p = DesignPlan.fromJson({...planJson, 'assumptions': ['Mobile first', ' ', 'Sample data']});
    for (final x in [p, p.approved(['Web', '']), p.approved(const []).reopened(), DesignPlan.fromJson(p.toJson())]) {
      expect(x.assumptions, ['Mobile first', 'Sample data']);
    }
    expect(p.toPrompt(), contains('Assumptions: Mobile first; Sample data'));
    final six = {...planJson, 'questions': [for (var i = 0; i < 6; i++) {'question': 'q$i'}]};
    expect(DesignPlan.fromJson(six).questions, hasLength(6)); // a saved one
    final c = await make([], plan: six);
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'Loan', input: InputKind.prompt);
    await c.read(workspaceViewModelProvider(chat.id).notifier).send('Build the loan screen');
    expect(c.read(chatByIdProvider(chat.id))!.messages.last.plan!.questions, hasLength(3)); // a new one
  });

  test('the agreed plan reads as one request', () {
    final p = DesignPlan.fromJson(planJson).approved(['Web', 'Yes']);
    expect(p.toPrompt(), contains('Summary: A loan-against-funds form'));
    expect(p.toPrompt(), contains('Screens: Loan form – Pick amount and tenure'));
    expect(p.toPrompt(), contains('- Show EMI live? → Yes'));
  });
}
