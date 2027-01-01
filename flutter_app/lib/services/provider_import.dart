import 'dart:convert';

import 'package:yaml/yaml.dart';

import '../data/models/models.dart';

/// Reads AI model settings pasted as JSON or YAML: our own form, or the usual
/// ones of editors and gateways (a `models` list, a provider with models under
/// it, a LiteLLM `model_list`). Whatever isn't in the text comes from [base].
///
/// Throws a [FormatException] whose message can be shown as it is.
List<LlmProvider> readProviders(String text, LlmProvider base) {
  final clean = text.trim().replaceFirst(RegExp(r'^```\w*\s*\n'), '').replaceFirst(RegExp(r'\n?```$'), '').trim();
  if (clean.isEmpty) throw const FormatException('Paste the settings here first.');
  final found = <LlmProvider>[];
  final parsed = _parse(clean);
  if (serviceAccount(clean) != null) {
    if (base.kind != LlmKind.geminiCloud) base = LlmProvider.blank(LlmKind.geminiCloud).copyWith(id: base.id);
    return [base.copyWith(apiKey: clean, googlePcSignIn: false, lastTest: null)];
  }
  _walk(parsed, const {}, '', base, found);
  if (found.isEmpty) {
    throw const FormatException('I found no AI model in this text. It needs at least an address and a model name, for example:\nbase_url: http://10.0.0.5:8000/v1\nmodel: qwen');
  }
  return found;
}

/// Whose service account file of Google Cloud this is; null when it isn't one.
({String email, String project})? serviceAccount(String text) {
  try {
    return switch (jsonDecode(text)) {
      {'type': 'service_account', 'client_email': final String email, 'project_id': final String project, 'private_key': final String _} => (email: email, project: project),
      _ => null,
    };
  } on FormatException {
    return null;
  }
}

Object? _parse(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    // Not JSON, or JSON with a small mistake that YAML allows.
  }
  try {
    return loadYaml(text);
  } on YamlException catch (e) {
    final at = e.span?.start;
    throw FormatException('This isn’t valid JSON or YAML${at == null ? '' : ' (line ${at.line + 1}, column ${at.column + 1})'}: ${e.message}');
  }
}

/// Every spelling (in small letters, without _ and -) of the settings we know.
const _names = <String, List<String>>{
  'name': ['name', 'displayname', 'title', 'label', 'llmdisplayname', 'modelname'],
  'kind': ['kind', 'provider', 'type', 'servertype', 'llmprovider'],
  'url': ['baseurl', 'apibase', 'apiurl', 'url', 'endpoint', 'apibaseurl', 'host', 'address', 'llmapiurl', 'openaiapibase', 'openaibaseurl'],
  'model': ['model', 'modelid', 'llmmodel', 'servedmodelname', 'modelname'],
  'key': ['apikey', 'key', 'token', 'apitoken', 'llmapikey', 'openaiapikey', 'geminiapikey', 'googleapikey', 'anthropicapikey', 'claudeapikey'],
  'context': ['contextwindow', 'contextlength', 'contextsize', 'numctx', 'maxmodellen', 'maxinputtokens', 'context'],
  'output': ['maxoutputtokens', 'maxtokens', 'maxcompletiontokens', 'numpredict', 'output'],
  'timeout': ['timeoutseconds', 'timeout', 'requesttimeout'],
  'parallel': ['maxparallel', 'maxparallelrequests', 'concurrency', 'requestsatonce'],
  'vision': ['vision', 'readsimages', 'llmreadsimages', 'supportsvision', 'multimodal'],
  'json': ['jsonmode'],
  'temperature': ['temperature'],
  'reasoning': ['reasoningeffort', 'reasoning'],
  'chatPath': ['chatpath'],
  'modelsPath': ['modelspath'],
  'authHeader': ['authheader'],
  'authPrefix': ['authprefix'],
  'project': ['project', 'projectid', 'vertexproject', 'googlecloudproject'],
  'location': ['location', 'region', 'vertexlocation', 'googlecloudlocation'],
  'headers': ['extraheaders', 'headers', 'customheaders', 'defaultheaders'],
};

/// Maps that only group settings of the entry they are in.
const _groups = {'options', 'litellmparams', 'config', 'settings', 'requestoptions', 'defaultcompletionoptions', 'completionoptions', 'parameters', 'limit', 'modelinfo'};

String _norm(Object? k) => k.toString().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

Map<String, Object?> _own(Map node) {
  final keys = {for (final e in node.entries) _norm(e.key): e.value};
  final out = <String, Object?>{};
  _names.forEach((field, spellings) {
    for (final s in spellings) {
      final v = keys[s];
      final fits = switch (field) { 'headers' => v is Map, 'temperature' => v is num || v is Map || v is String && double.tryParse(v.trim()) != null, _ => v is String || v is num || v is bool };
      if (fits) {
        out[field] = v;
        break;
      }
    }
  });
  // GEMINI_API_KEY and the like also say whose key it is.
  final whose = [for (final s in const ['gemini', 'google', 'anthropic', 'claude', 'openai']) if (keys['${s}apikey'] != null) s].firstOrNull;
  if (whose != null) out['keyOf'] = whose;
  for (final g in _groups) {
    if (keys[g] case final Map m) {
      final inner = _own(m);
      if (g == 'litellmparams') inner['model'] = inner['model']?.toString().replaceFirst(RegExp(r'^(openai|hosted_vllm|vllm|custom_openai)/'), '');
      out.addAll({for (final e in inner.entries) if (e.value != null) e.key: e.value});
    }
  }
  return out;
}

/// [id] is the key this node stands under: often a provider's or model's name.
bool _walk(Object? node, Map<String, Object?> above, String id, LlmProvider base, List<LlmProvider> found, {bool isModel = false}) {
  if (node is List) {
    var any = false;
    for (final x in node) {
      any = _walk(x is String && isModel ? {'model': x} : x, above, '', base, found, isModel: isModel) || any;
    }
    return any;
  }
  if (node is! Map && !(isModel && node == null)) return false;
  final map = node is Map ? node : const {};
  final own = _own(map);
  if (isModel) {
    own['model'] ??= id.isNotEmpty ? id : map['id'] ?? own['name'];
    own['name'] ??= own['model'];
  }
  final all = {...above, ...own};
  var any = false;
  for (final e in map.entries) {
    final k = _norm(e.key);
    if (e.value is! Map && e.value is! List || _groups.contains(k) || _names['headers']!.contains(k) || k == 'temperature') continue;
    final list = k == 'models';
    if (list && e.value is Map) {
      for (final m in (e.value as Map).entries) {
        any = _walk(m.value, all, m.key.toString(), base, found, isModel: true) || any;
      }
    } else {
      any = _walk(e.value, all, e.key.toString(), base, found, isModel: list) || any;
    }
  }
  if (any) return true;
  final service = _service(all);
  if (all['url'] == null && service == null) return false;
  // The key of a service tells its models; a company server's have to be named.
  if ('${all['model'] ?? ''}'.trim().isEmpty && (service == null || '${all['key'] ?? ''}'.trim().isEmpty)) return false;
  found.add(_provider(all, base));
  return true;
}

/// Gemini, Claude or OpenAI itself: by its address, or by its name when there
/// is none. With another address it is a server of the company.
LlmKind? _service(Map<String, Object?> j) {
  final host = Uri.tryParse(j['url']?.toString().trim() ?? '')?.host ?? '';
  for (final k in LlmKind.values.where((k) => k.isOutside)) {
    if (host == Uri.parse(k.defaultBaseUrl).host) return k;
    if (k == LlmKind.geminiCloud && host.endsWith('-aiplatform.googleapis.com')) return k; // one region's
  }
  if (j['url'] != null) return null;
  return switch (_norm(j['kind'] ?? j['keyOf'] ?? '')) {
    'gemini' || 'google' || 'googlegemini' => LlmKind.gemini,
    'geminicloud' || 'vertex' || 'vertexai' || 'googlecloud' || 'googlevertex' => LlmKind.geminiCloud,
    'claude' || 'anthropic' || 'anthropicclaude' => LlmKind.claude,
    'openai' || 'codex' || 'openaicloud' => LlmKind.openAiCloud,
    _ => null,
  };
}

LlmProvider _provider(Map<String, Object?> j, LlmProvider base) {
  final service = _service(j);
  if (service != null) {
    if (base.kind != service) base = LlmProvider.blank(service).copyWith(id: base.id);
    j = {...j, 'url': service.defaultBaseUrl};
  } else if (base.kind.isOutside) {
    base = LlmProvider.blank(LlmKind.openAiCompatible).copyWith(id: base.id);
  }
  String? text(String f) => j[f]?.toString().trim();
  int? number(String f) => switch (j[f]) { final num n => n.toInt(), final String s => int.tryParse(s.trim()), _ => null };
  bool? yes(String f) => switch (j[f]) { final bool b => b, final String s => s.toLowerCase() == 'true' || s.toLowerCase() == 'yes', _ => null };

  var url = text('url')!;
  if (!url.contains('://')) url = 'http://$url';
  url = url.replaceFirst(RegExp(r'/+$'), '').replaceFirst(RegExp(r'/chat/completions$'), '');
  if ((Uri.tryParse(url)?.path ?? 'x').isEmpty) url = '$url/v1';

  final kindText = _norm(j['kind'] ?? '');
  final kind = service ?? switch (kindText) {
    'vllm' || 'hostedvllm' => LlmKind.vllm,
    'ollama' => LlmKind.ollama,
    'lmstudio' => LlmKind.lmStudio,
    'llamacpp' => LlmKind.llamaCpp,
    _ when kindText.contains('openai') || kindText == 'custom' => LlmKind.openAiCompatible,
    _ => Uri.tryParse(url)?.port == 11434 ? LlmKind.ollama : base.kind,
  };
  final key = text('key');
  final reference = key == null || key.isEmpty || key.contains(RegExp(r'^\$|\{\{|^\{|^os\.environ|^<')); // names a key kept elsewhere
  final file = reference ? null : serviceAccount(key);
  final pc = kind == LlmKind.geminiCloud && file == null && (text('project') ?? '').isNotEmpty;
  final t = j['temperature'];
  double? temp(String f) => double.tryParse('${t is Map ? t[f] : t}'.trim());
  final output = number('output');
  var context = number('context');
  if (context == null && output != null && output > base.contextWindow) context = output;
  var seconds = number('timeout');
  if (seconds != null && seconds >= 10000) seconds ~/= 1000; // some write milliseconds

  return base.copyWith(
    name: (text('name') ?? '').isEmpty ? text('model') : text('name'),
    kind: kind,
    baseUrl: url,
    model: text('model'),
    apiKey: pc ? '' : reference ? null : key,
    googlePcSignIn: kind == LlmKind.geminiCloud ? pc : null,
    project: text('project'),
    location: text('location'),
    contextWindow: context,
    maxOutputTokens: output ?? (context != null && context < base.maxOutputTokens ? context ~/ 2 : null),
    timeoutSeconds: seconds,
    maxParallel: number('parallel'),
    vision: yes('vision'),
    jsonMode: yes('json'),
    tempQuestions: temp('questions'),
    tempHtml: temp('html'),
    tempFlutter: temp('flutter'),
    reasoning: ReasoningEffort.values.where((r) => r.name == text('reasoning')).firstOrNull,
    chatPath: text('chatPath'),
    modelsPath: text('modelsPath'),
    authHeader: text('authHeader'),
    authPrefix: j['authPrefix']?.toString(),
    extraHeaders: j['headers'] is Map ? {for (final e in (j['headers'] as Map).entries) e.key.toString(): e.value.toString()} : null,
    lastTest: null,
  );
}
