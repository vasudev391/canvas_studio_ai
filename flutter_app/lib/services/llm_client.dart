import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/network/api_client.dart' show ApiException;
import '../data/sources/llm_probe.dart' show looksSelfHosted, outsideAddress;
import '../data/models/models.dart';

/// Talks to any OpenAI-compatible model server (vLLM, Ollama, LM Studio,
/// llama.cpp, a company gateway): POST {baseUrl}{chatPath}.
///
/// Streams the answer as it is written, so the user sees progress.
class LlmClient {
  LlmClient(this._client);
  final http.Client _client;

  /// [messages] use the OpenAI shape: {role, content}. Content can be a
  /// string or a list of parts ({type: text} / {type: image_url}).
  Stream<String> chat({
    required LlmProvider provider,
    String? apiKey,
    required List<Map<String, dynamic>> messages,
    required double temperature,
    bool json = false,
  }) async* {
    final base = provider.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final path = provider.chatPath.trim().isEmpty ? '/chat/completions' : (provider.chatPath.startsWith('/') ? provider.chatPath : '/${provider.chatPath}');
    // Ollama takes the context length only through its own API; through /v1 it
    // keeps the server's 4096, too small for a document (same as the backend).
    final native = provider.kind == LlmKind.ollama && base.endsWith('/v1') && path == '/chat/completions';
    final uri = Uri.tryParse(native ? '${base.substring(0, base.length - 3)}/api/chat' : '$base$path');
    if (uri == null || uri.host.isEmpty) throw const ApiException('The model address is not valid. Check Settings → AI model.');
    if (!looksSelfHosted(base)) throw const ApiException(outsideAddress);
    if (provider.model.trim().isEmpty) throw const ApiException('No model name is set. Check Settings → AI model.');

    final key = apiKey ?? provider.apiKey;
    final req = http.Request('POST', uri)
      ..headers.addAll({
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream, application/json',
        ...provider.extraHeaders,
        if (key != null && key.isNotEmpty) (provider.authHeader.trim().isEmpty ? 'Authorization' : provider.authHeader.trim()): '${provider.authPrefix}$key',
      })
      ..body = jsonEncode(native ? _ollamaBody(provider, messages, temperature, json) : {
        'model': provider.model,
        'messages': messages,
        'temperature': temperature,
        'max_tokens': provider.maxOutputTokens,
        'stream': true,
        if (json && provider.jsonMode) 'response_format': {'type': 'json_object'},
        // Qwen 3 on vLLM: turn "thinking" on or off.
        if (provider.kind == LlmKind.vllm) 'chat_template_kwargs': {'enable_thinking': provider.reasoning != ReasoningEffort.off},
      });

    final http.StreamedResponse res;
    try {
      res = await _client.send(req).timeout(Duration(seconds: provider.timeoutSeconds));
    } on TimeoutException {
      throw ApiException('${provider.name} didn’t answer in ${provider.timeoutSeconds} s.');
    } on http.ClientException catch (e) {
      throw ApiException('Can’t reach ${provider.name} (${uri.host}): ${e.message}');
    }

    if (res.statusCode != 200) {
      final body = await res.stream.bytesToString();
      throw ApiException('${provider.name} answered ${res.statusCode}: ${_errorText(body)}', statusCode: res.statusCode);
    }

    final isSse = (res.headers['content-type'] ?? '').contains('event-stream');
    final lines = res.stream.transform(utf8.decoder).transform(const LineSplitter()).timeout(Duration(seconds: provider.timeoutSeconds));

    if (native) {
      await for (final line in lines) {
        if (line.trim().isEmpty) continue;
        final j = jsonDecode(line) as Map<String, dynamic>;
        if (j['error'] != null) throw ApiException('${provider.name}: ${j['error']}');
        final piece = (j['message'] as Map?)?['content'];
        if (piece is String && piece.isNotEmpty) yield piece;
      }
      return;
    }

    if (!isSse) {
      // Server ignored "stream": read the whole JSON answer.
      final body = await lines.join('\n');
      final j = jsonDecode(body);
      final text = (j is Map ? ((j['choices'] as List?)?.firstOrNull as Map?)?['message']?['content'] : null)?.toString() ?? '';
      yield text;
      return;
    }

    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data == '[DONE]') break;
      try {
        final j = jsonDecode(data) as Map<String, dynamic>;
        final delta = ((j['choices'] as List?)?.firstOrNull as Map?)?['delta'] as Map?;
        final piece = delta?['content'];
        if (piece is String && piece.isNotEmpty) yield piece;
      } on FormatException {
        // keep-alive or partial line: skip
      }
    }
  }

  static Map<String, dynamic> _ollamaBody(LlmProvider p, List<Map<String, dynamic>> messages, double temperature, bool json) => {
        'model': p.model,
        'stream': true,
        'think': p.reasoning != ReasoningEffort.off && p.reasoning != ReasoningEffort.low,
        'options': {'temperature': temperature, 'num_ctx': p.contextWindow, 'num_predict': p.maxOutputTokens},
        if (json && p.jsonMode) 'format': 'json',
        'messages': [
          for (final m in messages)
            if (m['content'] case final List parts)
              {
                'role': m['role'],
                'content': [for (final x in parts) if (x['type'] == 'text') x['text']].join('\n'),
                'images': [for (final x in parts) if (x['type'] == 'image_url') (x['image_url']['url'] as String).split(',').last],
              }
            else
              m,
        ],
      };

  /// Convenience: the whole answer as one string, "thinking" removed.
  Future<String> complete({required LlmProvider provider, String? apiKey, required List<Map<String, dynamic>> messages, required double temperature, bool json = false}) async {
    final b = StringBuffer();
    await for (final p in chat(provider: provider, apiKey: apiKey, messages: messages, temperature: temperature, json: json)) {
      b.write(p);
    }
    return stripThinking(b.toString());
  }

  static String _errorText(String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map) return (j['error'] is Map ? j['error']['message'] : j['error'] ?? j['detail'] ?? j['message'] ?? body).toString();
    } on FormatException {
      // not JSON
    }
    return body.length > 300 ? '${body.substring(0, 300)}…' : body;
  }
}

/// Qwen 3 may write its reasoning in <think>…</think>; never show or keep it.
String stripThinking(String s) => s.replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '').replaceAll(RegExp(r'^[\s\S]*?</think>', caseSensitive: false), '').trim();
