import 'package:flutter/painting.dart';

/// Immutable data classes. ViewModels replace objects with `copyWith`
/// instead of changing them, so Riverpod always sees the change.
///
/// `fromJson` matches what the FastAPI backend should send (snake_case keys).

enum AnalysisStatus { analysed, analysing, stale }

enum InputKind { prompt, screenshot, srs }

enum Sender { user, ai }

enum Access { private, organisation, people }

/// How the sample generated screen lays out its summary section.
enum SummaryLayout { rows, gradientCard, splitCard }

T _enum<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.firstWhere((v) => v.name == name, orElse: () => fallback);

DateTime _date(Object? v) => v is String ? DateTime.tryParse(v) ?? DateTime.now() : DateTime.now();

List<String> _strings(Object? v) => v is List ? v.map((e) => e.toString()).toList() : const [];

// ---------------------------------------------------------------- Account

class UserProfile {
  const UserProfile({required this.name, required this.email, required this.department, required this.role});
  final String name;
  final String email;
  final String department;
  final String role;

  String get initials => name.split(' ').where((p) => p.isNotEmpty).map((p) => p[0]).take(2).join().toUpperCase();

  factory UserProfile.fromJson(Map<String, dynamic> j) => UserProfile(
        name: j['name'] as String? ?? '',
        email: j['email'] as String? ?? '',
        department: j['department'] as String? ?? '',
        role: j['role'] as String? ?? '',
      );
}

// --------------------------------------------------------------- Projects

class ReferenceProject {
  const ReferenceProject({
    required this.id,
    required this.name,
    required this.path,
    required this.flutterVersion,
    required this.stateManagement,
    required this.widgetCount,
    required this.chatCount,
    this.status = AnalysisStatus.analysed,
    this.progress = 1,
  });

  final String id;
  final String name;
  final String path;
  final String flutterVersion;
  final String stateManagement;
  final int widgetCount;
  final int chatCount;
  final AnalysisStatus status;
  final double progress; // 0..1 while analysing

  ReferenceProject copyWith({AnalysisStatus? status, double? progress, int? widgetCount, String? flutterVersion, String? stateManagement}) => ReferenceProject(
        id: id,
        name: name,
        path: path,
        flutterVersion: flutterVersion ?? this.flutterVersion,
        stateManagement: stateManagement ?? this.stateManagement,
        widgetCount: widgetCount ?? this.widgetCount,
        chatCount: chatCount,
        status: status ?? this.status,
        progress: progress ?? this.progress,
      );

  factory ReferenceProject.fromJson(Map<String, dynamic> j) => ReferenceProject(
        id: j['id'].toString(),
        name: j['name'] as String? ?? '',
        path: j['path'] as String? ?? '',
        flutterVersion: j['flutter_version'] as String? ?? '—',
        stateManagement: j['state_management'] as String? ?? '—',
        widgetCount: (j['widget_count'] as num?)?.toInt() ?? 0,
        chatCount: (j['chat_count'] as num?)?.toInt() ?? 0,
        status: _enum(AnalysisStatus.values, j['status'], AnalysisStatus.analysed),
        progress: (j['progress'] as num?)?.toDouble() ?? 1,
      );
}

class ColorToken {
  const ColorToken(this.name, this.rgb);
  final String name;
  final int rgb; // 0xRRGGBB
  Color get color => Color(0xFF000000 | rgb);
  String get hex => '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';

  factory ColorToken.fromJson(Map<String, dynamic> j) =>
      ColorToken(j['name'] as String? ?? '', int.tryParse((j['hex'] as String? ?? '000000').replaceAll('#', ''), radix: 16) ?? 0);
}

class TypeToken {
  const TypeToken(this.name, this.sample, this.size, this.lineHeight, this.weight);
  final String name;
  final String sample;
  final double size;
  final double lineHeight;
  final int weight;

  factory TypeToken.fromJson(Map<String, dynamic> j) => TypeToken(
        j['name'] as String? ?? '',
        j['sample'] as String? ?? 'Sample text',
        (j['size'] as num?)?.toDouble() ?? 14,
        (j['line_height'] as num?)?.toDouble() ?? 20,
        (j['weight'] as num?)?.toInt() ?? 400,
      );
}

class CommonWidget {
  const CommonWidget(this.name, this.kind, this.uses, {this.reuse = true});
  final String name;
  final String kind;
  final int uses;
  final bool reuse; // false = "Don't reuse"

  CommonWidget copyWith({bool? reuse}) => CommonWidget(name, kind, uses, reuse: reuse ?? this.reuse);

  factory CommonWidget.fromJson(Map<String, dynamic> j) => CommonWidget(
        j['name'] as String? ?? '',
        j['kind'] as String? ?? '',
        (j['uses'] as num?)?.toInt() ?? 0,
        reuse: j['reuse'] as bool? ?? true,
      );
}

/// What the analysis found in a reference project.
class DesignProfile {
  const DesignProfile({
    required this.colors,
    required this.type,
    required this.spacing,
    required this.radii,
    required this.fontFamily,
    required this.folders,
    required this.conventions,
    required this.hardCodedColours,
    required this.widgets,
    required this.scannedFiles,
  });
  final List<ColorToken> colors;
  final List<TypeToken> type;
  final List<int> spacing;
  final List<int> radii;
  final String fontFamily;
  final String folders;
  final Map<String, String> conventions;
  final int hardCodedColours;
  final List<CommonWidget> widgets;
  final int scannedFiles;

  DesignProfile copyWith({List<CommonWidget>? widgets}) => DesignProfile(
        colors: colors,
        type: type,
        spacing: spacing,
        radii: radii,
        fontFamily: fontFamily,
        folders: folders,
        conventions: conventions,
        hardCodedColours: hardCodedColours,
        widgets: widgets ?? this.widgets,
        scannedFiles: scannedFiles,
      );

  factory DesignProfile.fromJson(Map<String, dynamic> j) => DesignProfile(
        colors: [for (final c in (j['colors'] as List? ?? const [])) ColorToken.fromJson(c as Map<String, dynamic>)],
        type: [for (final t in (j['type'] as List? ?? const [])) TypeToken.fromJson(t as Map<String, dynamic>)],
        spacing: [for (final v in (j['spacing'] as List? ?? const [])) (v as num).toInt()],
        radii: [for (final v in (j['radii'] as List? ?? const [])) (v as num).toInt()],
        fontFamily: j['font_family'] as String? ?? '',
        folders: j['folders'] as String? ?? '',
        conventions: Map<String, String>.from(j['conventions'] as Map? ?? const {}),
        hardCodedColours: (j['hard_coded_colours'] as num?)?.toInt() ?? 0,
        widgets: [for (final w in (j['widgets'] as List? ?? const [])) CommonWidget.fromJson(w as Map<String, dynamic>)],
        scannedFiles: (j['scanned_files'] as num?)?.toInt() ?? 0,
      );
}

// ------------------------------------------------------------------ Chats

class GenStep {
  const GenStep(this.label, {this.done = false});
  final String label;
  final bool done;
  GenStep finished() => GenStep(label, done: true);
}

class ChatMessage {
  const ChatMessage({
    required this.sender,
    required this.text,
    this.revision,
    this.reused = const [],
    this.created = const [],
    this.steps = const [],
    this.pending = false,
  });
  final Sender sender;
  final String text;
  final String? revision;
  final List<String> reused;
  final List<String> created;
  final List<GenStep> steps;
  final bool pending;

  ChatMessage copyWith({String? text, String? revision, List<String>? reused, List<GenStep>? steps, bool? pending}) => ChatMessage(
        sender: sender,
        text: text ?? this.text,
        revision: revision ?? this.revision,
        reused: reused ?? this.reused,
        created: created,
        steps: steps ?? this.steps,
        pending: pending ?? this.pending,
      );

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        sender: _enum(Sender.values, j['sender'], Sender.ai),
        text: j['text'] as String? ?? '',
        revision: j['revision'] as String?,
        reused: _strings(j['reused']),
        created: _strings(j['created']),
        steps: [for (final s in _strings(j['steps'])) GenStep(s, done: true)],
      );
}

/// One saved generation. Never overwritten; restoring makes a new one.
class Revision {
  const Revision({
    required this.id,
    required this.note,
    required this.time,
    required this.layout,
    this.diff = '',
    this.alternative = false,
    this.html,
  });
  final String id;
  final String note;
  final DateTime time;
  final SummaryLayout layout; // drives the sample preview until real HTML/Dart arrives
  final String diff;
  final bool alternative;
  final String? html; // phase 1 output from the backend

  factory Revision.fromJson(Map<String, dynamic> j) => Revision(
        id: j['id'].toString(),
        note: j['note'] as String? ?? '',
        time: _date(j['created_at']),
        layout: _enum(SummaryLayout.values, j['layout'], SummaryLayout.gradientCard),
        diff: j['diff'] as String? ?? '',
        alternative: j['alternative'] as bool? ?? false,
        html: j['html'] as String?,
      );
}

class Chat {
  const Chat({
    required this.id,
    required this.title,
    required this.projectId,
    required this.input,
    required this.updated,
    required this.messages,
    required this.revisions,
    this.archived = false,
  });
  final String id;
  final String title;
  final String projectId;
  final InputKind input;
  final DateTime updated;
  final List<ChatMessage> messages;
  final List<Revision> revisions;
  final bool archived;

  Revision? get current => revisions.isEmpty ? null : revisions.last;
  String get lastLine => messages.isEmpty ? '' : '${messages.last.sender == Sender.user ? 'You' : 'AI'}: ${messages.last.text}';

  Chat copyWith({String? title, DateTime? updated, List<ChatMessage>? messages, List<Revision>? revisions, bool? archived}) => Chat(
        id: id,
        title: title ?? this.title,
        projectId: projectId,
        input: input,
        updated: updated ?? this.updated,
        messages: messages ?? this.messages,
        revisions: revisions ?? this.revisions,
        archived: archived ?? this.archived,
      );

  factory Chat.fromJson(Map<String, dynamic> j) => Chat(
        id: j['id'].toString(),
        title: j['title'] as String? ?? 'Untitled',
        projectId: j['project_id'].toString(),
        input: _enum(InputKind.values, j['input'], InputKind.prompt),
        updated: _date(j['updated_at']),
        messages: [for (final m in (j['messages'] as List? ?? const [])) ChatMessage.fromJson(m as Map<String, dynamic>)],
        revisions: [for (final r in (j['revisions'] as List? ?? const [])) Revision.fromJson(r as Map<String, dynamic>)],
        archived: j['archived'] as bool? ?? false,
      );
}

// ------------------------------------------------------------- Prototypes

class Prototype {
  const Prototype({
    required this.id,
    required this.name,
    required this.projectId,
    required this.screens,
    required this.revision,
    required this.access,
    required this.updated,
    this.people = const [],
    this.link = '',
  });
  final String id;
  final String name;
  final String projectId;
  final int screens;
  final String revision;
  final Access access;
  final DateTime updated;
  final List<String> people;
  final String link;

  Prototype copyWith({Access? access, List<String>? people}) => Prototype(
        id: id,
        name: name,
        projectId: projectId,
        screens: screens,
        revision: revision,
        access: access ?? this.access,
        updated: updated,
        people: people ?? this.people,
        link: link,
      );

  factory Prototype.fromJson(Map<String, dynamic> j) => Prototype(
        id: j['id'].toString(),
        name: j['name'] as String? ?? '',
        projectId: j['project_id'].toString(),
        screens: (j['screens'] as num?)?.toInt() ?? 0,
        revision: j['revision'] as String? ?? '',
        access: _enum(Access.values, j['access'], Access.private),
        updated: _date(j['updated_at']),
        people: _strings(j['people']),
        link: j['link'] as String? ?? '',
      );
}

// ----------------------------------------------------------------- Inputs

class SrsScreen {
  const SrsScreen(this.code, this.name, this.summary, this.refs, {this.selected = true});
  final String code;
  final String name;
  final String summary;
  final String refs;
  final bool selected;
  SrsScreen toggled() => SrsScreen(code, name, summary, refs, selected: !selected);
}

class SrsParagraph {
  const SrsParagraph(this.screen, this.text);
  final String? screen; // which extracted screen this requirement feeds
  final String text;
}

class SrsAnalysis {
  const SrsAnalysis({required this.fileName, required this.pages, required this.paragraphs, required this.screens, required this.question});
  final String fileName;
  final int pages;
  final List<SrsParagraph> paragraphs;
  final List<SrsScreen> screens;
  final String? question; // something the SRS doesn't say

  SrsAnalysis copyWith({List<SrsScreen>? screens}) =>
      SrsAnalysis(fileName: fileName, pages: pages, paragraphs: paragraphs, screens: screens ?? this.screens, question: question);
}

class DetectedPart {
  const DetectedPart(this.label, this.widget, this.match, this.rect);
  final String label;
  final String? widget; // null = no match in project
  final int match;
  final Rect rect; // relative 0..1 in the screenshot
}

class ColourMatch {
  const ColourMatch(this.found, this.token, this.tokenName);
  final int found;
  final int token;
  final String tokenName;
}

class ScreenshotAnalysis {
  const ScreenshotAnalysis({required this.fileName, required this.parts, required this.colours, required this.spacingNote});
  final String fileName;
  final List<DetectedPart> parts;
  final List<ColourMatch> colours;
  final String spacingNote;
}

/// Progress events while the AI generates a screen.
class GenerationEvent {
  const GenerationEvent.step(this.step)
      : revision = null,
        reply = null,
        reused = const [];
  const GenerationEvent.done({required Revision this.revision, required String this.reply, this.reused = const []}) : step = null;
  final String? step;
  final Revision? revision;
  final String? reply;
  final List<String> reused;
  bool get isDone => revision != null;
}

// -------------------------------------------------------- AI model provider

/// Which kind of server hosts the model. All speak the OpenAI-compatible
/// API (`/v1/chat/completions`, `/v1/models`); the kind only sets defaults.
enum LlmKind { vllm, ollama, lmStudio, llamaCpp, openAiCompatible }

extension LlmKindX on LlmKind {
  String get label => switch (this) {
        LlmKind.vllm => 'vLLM (NJ server)',
        LlmKind.ollama => 'Ollama',
        LlmKind.lmStudio => 'LM Studio',
        LlmKind.llamaCpp => 'llama.cpp server',
        LlmKind.openAiCompatible => 'Custom on-prem server',
      };
  String get defaultBaseUrl => switch (this) {
        LlmKind.vllm => 'http://[server-ip]:8000/v1',
        LlmKind.ollama => 'http://localhost:11434/v1',
        LlmKind.lmStudio => 'http://localhost:1234/v1',
        LlmKind.llamaCpp => 'http://localhost:8080/v1',
        LlmKind.openAiCompatible => 'http://',
      };
  bool get needsKeyByDefault => this == LlmKind.vllm || this == LlmKind.openAiCompatible;
}

enum ReasoningEffort { off, low, medium, high }

/// One configured model endpoint. The API key is write-only: the server
/// keeps it and only tells the app whether one is set ([hasApiKey]).
class LlmProvider {
  const LlmProvider({
    required this.id,
    required this.name,
    required this.kind,
    required this.baseUrl,
    required this.model,
    this.apiKey,
    this.hasApiKey = false,
    this.tempQuestions = 0.20,
    this.tempHtml = 0.15,
    this.tempFlutter = 0.10,
    this.maxOutputTokens = 8192,
    this.contextWindow = 32768,
    this.timeoutSeconds = 180,
    this.maxParallel = 2,
    this.reasoning = ReasoningEffort.low,
    this.chatPath = '/chat/completions',
    this.modelsPath = '/models',
    this.authHeader = 'Authorization',
    this.authPrefix = 'Bearer ',
    this.extraHeaders = const {},
    this.vision = false,
    this.jsonMode = true,
    this.lastTest,
  });

  final String id; // empty = not saved yet
  final String name;
  final LlmKind kind;
  final String baseUrl;
  final String model;
  final String? apiKey; // only set when the user typed a new one
  final bool hasApiKey;
  final double tempQuestions; // clarifying questions about the SRS
  final double tempHtml; // HTML prototype
  final double tempFlutter; // HTML → Dart conversion
  final int maxOutputTokens;
  final int contextWindow;
  final int timeoutSeconds;
  final int maxParallel; // requests at once (3 laptops share one GPU)
  final ReasoningEffort reasoning;
  // Custom on-prem servers / company gateways:
  final String chatPath; // appended to baseUrl
  final String modelsPath; // used by "Test connection"
  final String authHeader; // e.g. Authorization, X-API-Key, api-key
  final String authPrefix; // e.g. "Bearer " (empty for raw keys)
  final Map<String, String> extraHeaders; // sent with every request
  final bool vision; // needed for Screenshot → UI
  final bool jsonMode;
  final LlmTestResult? lastTest;

  bool get isNew => id.isEmpty;

  static LlmProvider blank(LlmKind kind) => LlmProvider(
        id: '',
        name: kind == LlmKind.vllm ? 'Qwen on NJ server' : kind.label,
        kind: kind,
        baseUrl: kind.defaultBaseUrl,
        model: kind == LlmKind.ollama ? 'qwen3:8b' : '',
      );

  LlmProvider copyWith({
    String? id,
    String? name,
    LlmKind? kind,
    String? baseUrl,
    String? model,
    Object? apiKey = _keep,
    bool? hasApiKey,
    double? tempQuestions,
    double? tempHtml,
    double? tempFlutter,
    int? maxOutputTokens,
    int? contextWindow,
    int? timeoutSeconds,
    int? maxParallel,
    ReasoningEffort? reasoning,
    String? chatPath,
    String? modelsPath,
    String? authHeader,
    String? authPrefix,
    Map<String, String>? extraHeaders,
    bool? vision,
    bool? jsonMode,
    Object? lastTest = _keep,
  }) =>
      LlmProvider(
        id: id ?? this.id,
        name: name ?? this.name,
        kind: kind ?? this.kind,
        baseUrl: baseUrl ?? this.baseUrl,
        model: model ?? this.model,
        apiKey: apiKey == _keep ? this.apiKey : apiKey as String?,
        hasApiKey: hasApiKey ?? this.hasApiKey,
        tempQuestions: tempQuestions ?? this.tempQuestions,
        tempHtml: tempHtml ?? this.tempHtml,
        tempFlutter: tempFlutter ?? this.tempFlutter,
        maxOutputTokens: maxOutputTokens ?? this.maxOutputTokens,
        contextWindow: contextWindow ?? this.contextWindow,
        timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
        maxParallel: maxParallel ?? this.maxParallel,
        reasoning: reasoning ?? this.reasoning,
        chatPath: chatPath ?? this.chatPath,
        modelsPath: modelsPath ?? this.modelsPath,
        authHeader: authHeader ?? this.authHeader,
        authPrefix: authPrefix ?? this.authPrefix,
        extraHeaders: extraHeaders ?? this.extraHeaders,
        vision: vision ?? this.vision,
        jsonMode: jsonMode ?? this.jsonMode,
        lastTest: lastTest == _keep ? this.lastTest : lastTest as LlmTestResult?,
      );
  static const _keep = Object();

  /// Sent to the backend. The key goes only when the user typed one.
  Map<String, dynamic> toJson() => {
        'name': name,
        'kind': kind.name,
        'base_url': baseUrl,
        'model': model,
        if (apiKey != null) 'api_key': apiKey,
        'temperature': {'questions': tempQuestions, 'html': tempHtml, 'flutter': tempFlutter},
        'max_output_tokens': maxOutputTokens,
        'context_window': contextWindow,
        'timeout_seconds': timeoutSeconds,
        'max_parallel': maxParallel,
        'reasoning_effort': reasoning.name,
        'chat_path': chatPath,
        'models_path': modelsPath,
        'auth_header': authHeader,
        'auth_prefix': authPrefix,
        'extra_headers': extraHeaders,
        'vision': vision,
        'json_mode': jsonMode,
      };

  factory LlmProvider.fromJson(Map<String, dynamic> j) {
    final t = j['temperature'] as Map? ?? const {};
    return LlmProvider(
      id: j['id'].toString(),
      name: j['name'] as String? ?? '',
      kind: _enum(LlmKind.values, j['kind'], LlmKind.openAiCompatible),
      baseUrl: j['base_url'] as String? ?? '',
      model: j['model'] as String? ?? '',
      hasApiKey: j['has_api_key'] as bool? ?? false,
      tempQuestions: (t['questions'] as num?)?.toDouble() ?? 0.20,
      tempHtml: (t['html'] as num?)?.toDouble() ?? 0.15,
      tempFlutter: (t['flutter'] as num?)?.toDouble() ?? 0.10,
      maxOutputTokens: (j['max_output_tokens'] as num?)?.toInt() ?? 8192,
      contextWindow: (j['context_window'] as num?)?.toInt() ?? 32768,
      timeoutSeconds: (j['timeout_seconds'] as num?)?.toInt() ?? 180,
      maxParallel: (j['max_parallel'] as num?)?.toInt() ?? 2,
      reasoning: _enum(ReasoningEffort.values, j['reasoning_effort'], ReasoningEffort.low),
      chatPath: j['chat_path'] as String? ?? '/chat/completions',
      modelsPath: j['models_path'] as String? ?? '/models',
      authHeader: j['auth_header'] as String? ?? 'Authorization',
      authPrefix: j['auth_prefix'] as String? ?? 'Bearer ',
      extraHeaders: Map<String, String>.from(j['extra_headers'] as Map? ?? const {}),
      vision: j['vision'] as bool? ?? false,
      jsonMode: j['json_mode'] as bool? ?? true,
      lastTest: j['last_test'] is Map ? LlmTestResult.fromJson(j['last_test'] as Map<String, dynamic>) : null,
    );
  }
}

class LlmTestResult {
  const LlmTestResult({required this.ok, required this.message, this.latencyMs, this.models = const [], this.modelFound = false, required this.at});
  final bool ok;
  final String message;
  final int? latencyMs;
  final List<String> models; // what the server says it serves
  final bool modelFound;
  final DateTime at;

  factory LlmTestResult.fromJson(Map<String, dynamic> j) => LlmTestResult(
        ok: j['ok'] as bool? ?? false,
        message: j['message'] as String? ?? '',
        latencyMs: (j['latency_ms'] as num?)?.toInt(),
        models: _strings(j['models']),
        modelFound: j['model_found'] as bool? ?? false,
        at: _date(j['at']),
      );
}

class LlmSettings {
  const LlmSettings({required this.providers, this.activeId});
  final List<LlmProvider> providers;
  final String? activeId;
  LlmProvider? get active => providers.where((p) => p.id == activeId).firstOrNull;
}
