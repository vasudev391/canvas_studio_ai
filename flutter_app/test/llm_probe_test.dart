import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/llm_probe.dart';

/// The app's own connection test (LOCAL_MODE) says the same as the server's.
void main() {
  final asked = <Map<String, dynamic>>[];
  Future<LlmTestResult> probe(http.Response models, http.Response chat) {
    asked.clear();
    return LlmProbe(MockClient((r) async {
      if (r.method == 'GET') return models;
      asked.add(jsonDecode(r.body) as Map<String, dynamic>);
      return chat;
    })).test(LlmProvider.blank(LlmKind.vllm).copyWith(baseUrl: 'http://q/v1', model: 'qwen4'));
  }

  http.Response json(int s, Object b) => http.Response(jsonEncode(b), s, headers: {'content-type': 'application/json'});
  final answer = json(200, {'choices': [{'message': {'content': 'OK'}}]});
  final listed = json(200, {'data': [{'id': 'qwen4'}]});

  test('asks the model a short question', () async {
    final r = await probe(listed, answer);
    expect((r.ok, r.modelFound), (true, true));
    expect(r.message, contains('answered'));
    expect(asked.single['max_tokens'], 16);
  });
  test('a listed model that fails is a failure', () async {
    final r = await probe(listed, json(500, {'error': 'out of memory'}));
    expect(r.ok, isFalse);
    expect(r.message, contains('out of memory'));
  });
  test('a gateway without a model list is fine', () async => expect((await probe(json(404, {}), answer)).ok, isTrue));
  test('a refused key stops there', () async {
    final r = await probe(json(401, {}), answer);
    expect((r.ok, asked.length), (false, 0));
  });
  test('another model on that server can be picked', () async {
    final r = await probe(json(200, {'data': [{'id': 'other'}]}), json(404, {'error': 'no such model'}));
    expect((r.ok, r.modelFound), (true, false));
    expect(r.models, ['other']);
  });
}
