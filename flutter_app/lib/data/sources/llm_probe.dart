import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/network/api_client.dart' show ApiException;
import '../../services/llm_client.dart';
import '../models/models.dart';

/// Checks an OpenAI-compatible server directly: GET {baseUrl}/models, then a
/// one-word question to the model.
///
/// Used while the app runs on mock data, so "Test connection" still talks to
/// your real Qwen server. With the backend on, the backend runs the same
/// check (POST /api/llm/test) because only the backend should call the model.
class LlmProbe {
  LlmProbe(this._client);
  final http.Client _client;

  Future<LlmTestResult> test(LlmProvider p, {String? apiKey}) async {
    final started = DateTime.now();
    final base = p.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final path = p.modelsPath.trim().isEmpty ? '/models' : (p.modelsPath.startsWith('/') ? p.modelsPath : '/${p.modelsPath}');
    final uri = Uri.tryParse('$base$path');
    if (uri == null || !uri.hasScheme || uri.host.isEmpty || base.contains('[')) {
      return LlmTestResult(ok: false, message: 'Enter the full server address, e.g. http://10.0.0.5:8000/v1', at: started);
    }
    if (!looksSelfHosted(base)) return LlmTestResult(ok: false, message: outsideAddress, at: started);
    try {
      final key = apiKey ?? p.apiKey;
      final res = await _client
          .get(uri, headers: {
            ...p.extraHeaders,
            if (key != null && key.isNotEmpty) (p.authHeader.trim().isEmpty ? 'Authorization' : p.authHeader.trim()): '${p.authPrefix}$key',
          })
          .timeout(const Duration(seconds: 10));
      final ms = DateTime.now().difference(started).inMilliseconds;
      if (res.statusCode == 401 || res.statusCode == 403) {
        return LlmTestResult(ok: false, message: 'Server reached, but the API key was refused (${res.statusCode}).', latencyMs: ms, at: started);
      }
      // A gateway may have no model list; the question below still tells.
      final body = res.statusCode == 200 ? jsonDecode(res.body) : null;
      final models = <String>[
        for (final m in (body is Map ? body['data'] as List? ?? const [] : const []))
          if (m is Map && m['id'] != null) m['id'].toString(),
      ];
      final listed = models.contains(p.model);
      if (p.model.isEmpty) {
        return LlmTestResult(
          ok: res.statusCode == 200,
          latencyMs: ms,
          models: models,
          at: started,
          message: res.statusCode != 200
              ? 'Server answered ${res.statusCode} at $path. Check the base URL (often ends with /v1) and the models path.'
              : models.isEmpty
                  ? 'Connected, but the server listed no models. Enter the model name.'
                  : 'Connected. Pick a model below.',
        );
      }
      final asked = DateTime.now();
      try {
        await LlmClient(_client).complete(
          provider: p.copyWith(maxOutputTokens: 16, timeoutSeconds: 60),
          apiKey: key,
          messages: const [{'role': 'user', 'content': 'Answer with the word OK.'}],
          temperature: 0,
        );
      } on ApiException catch (e) {
        if (models.isNotEmpty && !listed) {
          return LlmTestResult(ok: true, latencyMs: ms, models: models, at: started, message: 'Connected, but “${p.model}” isn’t served here. Pick one below.');
        }
        return LlmTestResult(ok: false, latencyMs: ms, models: models, modelFound: listed, at: started, message: 'The model didn’t answer: ${e.message}');
      }
      final took = DateTime.now().difference(asked).inMilliseconds;
      return LlmTestResult(ok: true, latencyMs: took, models: models, modelFound: true, at: started, message: 'Connected. “${p.model}” answered in ${(took / 1000).toStringAsFixed(1)} s.');
    } on TimeoutException {
      return LlmTestResult(ok: false, message: 'No answer in 10 seconds. Is the server running and reachable from this computer?', at: started);
    } on http.ClientException catch (e) {
      return LlmTestResult(ok: false, message: 'Can’t reach ${uri.host}:${uri.port} — ${e.message}. (In a web build the server must also allow CORS.)', at: started);
    } on FormatException {
      return LlmTestResult(ok: false, message: 'The server answered, but not with OpenAI-style JSON.', at: started);
    }
  }
}

const outsideAddress = 'Use a self-hosted model: an address on this computer or the company network, such as http://10.0.0.5:8000/v1.';

/// Only self-hosted models are allowed. Without a server this blocks an
/// address; with one it warns, and the server checks where the name leads.
bool looksSelfHosted(String url) {
  final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
  if (host.isEmpty) return true; // nothing typed yet
  if (host == 'localhost' || host == '::1' || host.endsWith('.local') || host.endsWith('.internal') || host.endsWith('.lan')) return true;
  if (!host.contains('.') && !host.contains(':') && int.tryParse(host) == null) return true; // a name only this network knows
  if (RegExp(r'(^|\.)(njgroup|njindia|njindiainvest)\.(in|com|net|co\.in)$').hasMatch(host)) return true;
  final ip = host.split('.').map(int.tryParse).toList();
  if (ip.length != 4 || ip.contains(null)) return false;
  final a = ip[0]!, b = ip[1]!;
  return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31);
}
