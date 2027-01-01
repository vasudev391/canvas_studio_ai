import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/core/network/api_client.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view/chat_text.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';
import 'package:nj_ui_studio/services/document_reader.dart';
import 'package:nj_ui_studio/services/file_analyst.dart';
import 'package:nj_ui_studio/services/intake.dart';
import 'package:nj_ui_studio/services/llm_client.dart';

import 'plan_first_test.dart' as plan;

Attachment book() => DocumentReader.read(id: 'x', name: 'brd.xlsx', bytes: File('test/fixtures/brd.xlsx').readAsBytesSync());

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reads a workbook tab by tab, with real values and shapes', () {
    final a = book();
    expect(a.parts.map((p) => p.title), ['Tab 1 of 4: Overview', 'Tab 2 of 4: Login fields', 'Tab 3 of 4: SIP wireframe', 'Tab 4 of 4: Dashboard image']);
    expect(a.parts[0].text, allOf(contains('Purpose | Partners start'), contains('Go live | 2027-01-15'), contains('Target share | 25%')));
    expect(a.parts[1].text, contains('OTP | Number | 6 digits, valid 3 minutes'));
    expect(a.parts[2].text, contains('[Start SIP] [Select fund (dropdown)] [Monthly amount] [SIP date] [Tenure]'));
    expect(a.parts[3].pictures, hasLength(1));
    expect(a.parts.map((p) => p.draw != null), [false, false, true, true]);
    expect(a.text, contains('=== Tab: Login fields ==='));
    expect(a.text, allOf(isNot(contains('9876543210')), isNot(contains('help@example.com')), contains('[e-mail] / [mobile]')));
  });

  test('hides personal data but not ordinary numbers', () {
    expect(hidePersonalData('ABCDE1234F, +91 98765 43210, 1234 5678 9012'), '[PAN], [mobile], [Aadhaar]');
    const fine = 'Rs 12,00,000 · 15000000000 · 6 digits · 2027-01-15 · 98.7654321012';
    expect(hidePersonalData(fine), fine);
  });

  test('each tab is read on its own, drawn tabs as a picture too', () async {
    final asked = <(String, String, int)>[];
    final steps = <String>[];
    final analyst = FileAnalyst(
      vision: true,
      onStep: steps.add,
      read: (title, text, pictures) async {
        asked.add((title, text, pictures.length));
        for (final p in pictures) {
          expect(p.take(4), [137, 80, 78, 71]); // PNG
        }
        if (title.contains('Login')) throw const ApiException('busy');
        return 'Notes on $title';
      },
    );
    final (:files, :findings) = await analyst.analyse([book()]);
    expect(asked.map((a) => a.$3), [0, 0, 1, 2]); // the drawn tab; the drawn tab and its picture
    expect(steps.first, 'Reading 1 of 4: Tab 1 of 4: Overview');
    expect(findings, hasLength(4));
    expect(findings[1].text, contains('couldn’t read this part (busy)')); // the others still count
    expect(files.first.text, startsWith('Notes on this file, part by part:\n[Tab 1 of 4: Overview]'));
    expect(files.first.text, contains('=== Tab: Overview ==='));
    expect(files.skip(1).map((f) => f.name), ['brd.xlsx – Tab 3 of 4  SIP wireframe.png', 'brd.xlsx – Tab 4 of 4  Dashboard image.png']);
  });

  test('says what it can’t look at, and leaves short files alone', () async {
    final analyst = FileAnalyst(vision: false, onStep: (_) {}, read: (_, __, pictures) async => pictures.isEmpty ? 'ok' : fail('no pictures for this model'));
    expect((await analyst.analyse([book()])).findings, hasLength(4));
    final short = DocumentReader.read(id: 't', name: 'a.txt', bytes: utf8.encode('A login screen'));
    expect((await analyst.analyse([short])).findings, isEmpty);
    final long = DocumentReader.read(id: 'l', name: 'srs.txt', bytes: utf8.encode(List.filled(400, 'The user enters a mobile number and an OTP here.').join('\n')));
    expect((await analyst.analyse([long])).findings.map((f) => f.title), ['Text, part 1 of 3', 'Text, part 2 of 3', 'Text, part 3 of 3']);
  });

  test('an HTML page is kept as it is and goes along whole', () async {
    final page = '<!DOCTYPE html><html><body><pre>a   b</pre>\n\n\n\n${List.filled(2500, '<p>One   more line of the page</p>').join('\n')}</body></html>';
    final a = DocumentReader.read(id: 'h', name: 'old.html', bytes: utf8.encode(page));
    expect(a.text, page); // the AI has to find its lines again
    final analyst = FileAnalyst(vision: false, onStep: (_) {}, read: (_, __, ___) async => fail('nothing to explain'));
    expect((await analyst.analyse([a])).files.single.text, page);
  });

  test('a long document is not cut', () {
    final a = DocumentReader.read(id: 'l', name: 'srs.txt', bytes: utf8.encode('${List.filled(3000, 'The user enters a mobile number and an OTP here.').join('\n')}\nTHE END'));
    expect(a.text, endsWith('THE END'));
    expect(a.note, isNull);
  });

  test('a workbook is explained in the chat, questions keep the plan, start builds it', () async {
    final sent = <Map<String, dynamic>>[];
    final c = await plan.make(sent);
    addTearDown(c.dispose);
    final chat = await c.read(chatsViewModelProvider.notifier).create(prompt: 'BRD', input: InputKind.prompt);
    final ws = c.read(workspaceViewModelProvider(chat.id).notifier)..addAttachments([book()]);
    Chat now() => c.read(chatByIdProvider(chat.id))!;
    await ws.send('');
    expect(sent, hasLength(5)); // four tabs, then the answer
    expect(now().messages.last.plan!.findings.map((f) => f.title).first, 'Tab 1 of 4: Overview');
    expect(now().revisions, isEmpty);
    await ws.send('start building the UI');
    expect(now().revisions, hasLength(1));
    expect(jsonEncode(sent.last['messages']), allOf(contains('Notes on this file'), contains('image_url')));
    expect(DesignPlan.fromJson(now().messages.firstWhere((m) => m.plan != null).plan!.toJson()).findings, hasLength(4)); // saved
  });

  test('when start and yes build the waiting plan', () {
    final waiting = ChatMessage(sender: Sender.ai, text: 'p', plan: DesignPlan.fromJson(plan.planJson));
    ChatMessage me(String t) => ChatMessage(sender: Sender.user, text: t);
    ChatMessage ai(String t, {bool error = false}) => ChatMessage(sender: Sender.ai, text: t, error: error);
    expect(planToConfirm([waiting, me('What is in tab 2?'), ai('The login fields.')], saying: 'yes'), 0);
    final asked = [waiting, me('Make it nicer'), ai('Do you want it blue?')];
    expect(planToConfirm(asked, saying: 'yes'), -1); // that yes means blue
    expect(planToConfirm(asked, saying: 'start building'), 0);
    expect(planToConfirm([waiting, me('Add an EMI table'), ai('That didn’t work', error: true)]), -1); // would leave out the table
    for (final t in ['start', 'Start building the UI', 'create UI', 'you can start now', 'ok start creating']) {
      expect(isStart(t), isTrue, reason: t);
    }
    for (final t in ['yes', 'don’t start', 'start with login', 'create a login screen']) {
      expect(isStart(t), isFalse, reason: t);
    }
  });

  test('Ollama gets the context length and the pictures', () async {
    late http.Request got;
    final client = LlmClient(MockClient((r) async {
      got = r;
      return http.Response('{"message":{"content":"Hel"}}\n{"message":{"content":"lo"},"done":true}\n', 200, headers: {'content-type': 'application/x-ndjson'});
    }));
    final p = LlmProvider.blank(LlmKind.ollama).copyWith(model: 'qwen3:8b');
    expect(await client.complete(provider: p, temperature: 0.1, messages: [
      {'role': 'user', 'content': [{'type': 'text', 'text': 'hi'}, {'type': 'image_url', 'image_url': {'url': 'data:image/png;base64,QUJD'}}]},
    ]), 'Hello');
    expect(got.url.path, '/api/chat');
    final body = jsonDecode(got.body) as Map;
    expect((body['options']['num_ctx'], body['think']), (16384, false));
    expect(body['messages'], [{'role': 'user', 'content': 'hi', 'images': ['QUJD']}]);
  });

  test('chat answers show bold, headings and bullets', () {
    expect(ChatText.spans('# Login\n- **Mobile** number\n2 ** 3').map((s) => s.text).join(), 'Login\n•  Mobile number\n2 ** 3');
  });
}
