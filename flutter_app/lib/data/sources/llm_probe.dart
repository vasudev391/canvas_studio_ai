import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/models.dart';

/// Checks an OpenAI-compatible server directly: GET {baseUrl}/models.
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
      if (res.statusCode != 200) {
        return LlmTestResult(ok: false, message: 'Server answered ${res.statusCode} at $path. Check the base URL (often ends with /v1) and the models path.', latencyMs: ms, at: started);
      }
      final body = jsonDecode(res.body);
      final models = <String>[
        for (final m in (body is Map ? body['data'] as List? ?? const [] : const []))
          if (m is Map && m['id'] != null) m['id'].toString(),
      ];
      final found = p.model.isNotEmpty && models.contains(p.model);
      return LlmTestResult(
        ok: true,
        latencyMs: ms,
        models: models,
        modelFound: found,
        at: started,
        message: models.isEmpty
            ? 'Connected in $ms ms, but the server listed no models.'
            : found
                ? 'Connected in $ms ms. “${p.model}” is available.'
                : p.model.isEmpty
                    ? 'Connected in $ms ms. Pick a model below.'
                    : 'Connected in $ms ms, but “${p.model}” isn’t served here. Pick one below.',
      );
    } on TimeoutException {
      return LlmTestResult(ok: false, message: 'No answer in 10 seconds. Is the server running and reachable from this computer?', at: started);
    } on http.ClientException catch (e) {
      return LlmTestResult(ok: false, message: 'Can’t reach ${uri.host}:${uri.port} — ${e.message}. (In a web build the server must also allow CORS.)', at: started);
    } on FormatException {
      return LlmTestResult(ok: false, message: 'The server answered, but not with OpenAI-style JSON.', at: started);
    }
  }
}

/// Hackathon rule: only self-hosted models. Flags addresses that don't look
/// like this computer or the company network. A warning, not a block.
bool looksSelfHosted(String url) {
  final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
  if (host.isEmpty) return true; // nothing typed yet
  if (host == 'localhost' || host == '::1' || host.endsWith('.local') || host.endsWith('.internal') || host.endsWith('.lan')) return true;
  if (host.contains('njgroup') || host.contains('njindia')) return true;
  final ip = host.split('.').map(int.tryParse).toList();
  if (ip.length != 4 || ip.contains(null)) return false;
  final a = ip[0]!, b = ip[1]!;
  return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31);
}
