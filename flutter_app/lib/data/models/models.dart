import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/painting.dart';

import 'admin_models.dart';

export 'admin_models.dart';

/// Immutable data classes. ViewModels replace objects with `copyWith`
/// instead of changing them, so Riverpod always sees the change.
///
/// `fromJson` / `toJson` are used both for the backend (snake_case keys) and
/// for saving on this device.

enum AnalysisStatus { analysed, analysing, stale }

enum InputKind { prompt, screenshot, srs }

enum Sender { user, ai }

T _enum<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.firstWhere((v) => v.name == name, orElse: () => fallback);

DateTime _date(Object? v) => v is String ? DateTime.tryParse(v) ?? DateTime.now() : DateTime.now();

List<String> _strings(Object? v) => v is List ? v.map((e) => e.toString()).toList() : const [];

// ---------------------------------------------------------------- Account

class UserProfile {
  const UserProfile({
    this.id = '',
    required this.name,
    required this.email,
    this.department = '',
    this.role = Role.user,
    this.status = AccountStatus.active,
    this.mustChangePassword = false,
  });
  final String id;
  final String name;
  final String email;
  final String department;
  final Role role;
  final AccountStatus status;
  final bool mustChangePassword;

  bool get isAdmin => role.isAdmin;
  bool get isSuperAdmin => role == Role.superAdmin;

  String get initials {
    final i = name.split(' ').where((p) => p.isNotEmpty).map((p) => p[0]).take(2).join().toUpperCase();
    return i.isEmpty ? '?' : i;
  }

  UserProfile copyWith({String? name, String? department, Role? role, AccountStatus? status, bool? mustChangePassword}) => UserProfile(
        id: id,
        name: name ?? this.name,
        email: email,
        department: department ?? this.department,
        role: role ?? this.role,
        status: status ?? this.status,
        mustChangePassword: mustChangePassword ?? this.mustChangePassword,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'department': department,
        'role': role.json,
        'status': status.name,
        'must_change_password': mustChangePassword,
      };

  factory UserProfile.fromJson(Map<String, dynamic> j) => UserProfile(
        id: j['id']?.toString() ?? '',
        name: j['name'] as String? ?? '',
        email: j['email'] as String? ?? '',
        department: j['department'] as String? ?? '',
        role: Role.parse(j['role']),
        status: AccountStatus.parse(j['status']),
        mustChangePassword: j['must_change_password'] as bool? ?? false,
      );
}

// ------------------------------------------------------------ Attachments

enum AttachmentKind { image, document, other }

/// A file the user uploaded (image, PDF, Word, Excel, text, code…).
/// [bytes] live in memory for this session; [text] is what was read out of
/// a document and sent to the model.
class Attachment {
  const Attachment({required this.id, required this.name, required this.mime, required this.size, this.bytes, this.text, this.note, this.parts = const [], this.loading = false});
  final String id;
  final String name;
  final String mime;
  final int size;
  final Uint8List? bytes;
  final String? text; // extracted document text (may be cut to fit the model)
  final String? note; // e.g. "Text could not be read from this PDF"
  final List<FilePart> parts; // what to read one at a time: tabs, pages, pictures
  final bool loading; // chosen, but not read yet

  Attachment withText(String text) => Attachment(id: id, name: name, mime: mime, size: size, bytes: bytes, text: text, note: note);

  AttachmentKind get kind => mime.startsWith('image/')
      ? AttachmentKind.image
      : text != null
          ? AttachmentKind.document
          : AttachmentKind.other;

  String get extension => name.contains('.') ? name.split('.').last.toLowerCase() : '';
  String get sizeLabel => size < 1024 ? '$size B' : size < 1048576 ? '${(size / 1024).toStringAsFixed(0)} KB' : '${(size / 1048576).toStringAsFixed(1)} MB';
  String? get dataUrl => bytes == null ? null : 'data:$mime;base64,${base64Encode(bytes!)}';

  /// Saved without the file itself (too large for device storage).
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'mime': mime, 'size': size, if (note != null) 'note': note};

  factory Attachment.fromJson(Map<String, dynamic> j) => Attachment(
        id: j['id'].toString(),
        name: j['name'] as String? ?? 'file',
        mime: j['mime'] as String? ?? 'application/octet-stream',
        size: (j['size'] as num?)?.toInt() ?? 0,
        note: j['note'] as String?,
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

  ReferenceProject copyWith({AnalysisStatus? status, double? progress, int? widgetCount, int? chatCount, String? flutterVersion, String? stateManagement}) => ReferenceProject(
        id: id,
        name: name,
        path: path,
        flutterVersion: flutterVersion ?? this.flutterVersion,
        stateManagement: stateManagement ?? this.stateManagement,
        widgetCount: widgetCount ?? this.widgetCount,
        chatCount: chatCount ?? this.chatCount,
        status: status ?? this.status,
        progress: progress ?? this.progress,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'path': path,
        'flutter_version': flutterVersion,
        'state_management': stateManagement,
        'widget_count': widgetCount,
        'chat_count': chatCount,
        'status': status.name,
        'progress': progress,
      };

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

  Map<String, dynamic> toJson() => {'name': name, 'hex': hex};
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

  Map<String, dynamic> toJson() => {'name': name, 'sample': sample, 'size': size, 'line_height': lineHeight, 'weight': weight};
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

  Map<String, dynamic> toJson() => {'name': name, 'kind': kind, 'uses': uses, 'reuse': reuse};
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
    this.modules = const [],
    this.missingModules = const [],
    this.gitUrl = '',
    this.gitBranch = '',
    this.kit = const {},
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
  final List<String> modules;
  final List<String> missingModules; // used by the project, outside its folder
  final String gitUrl; // '' = read from a folder
  final String gitBranch;

  /// The team's design kit: rules, exact values, and HTML examples of widgets,
  /// patterns and screens. The server picks what each screen needs.
  final Map<String, dynamic> kit;

  /// Nothing the AI could follow.
  bool get isEmpty => colors.isEmpty && type.isEmpty && widgets.isEmpty && kit.isEmpty;

  /// With the values of the team's [kit], which count more than what a scan of
  /// the code found. Widgets that are only in the code stay.
  DesignProfile withKit(DesignProfile kit) {
    final scanned = {for (final w in widgets) w.name: w};
    return DesignProfile(
      colors: kit.colors.isEmpty ? colors : kit.colors,
      type: kit.type.isEmpty ? type : kit.type,
      spacing: kit.spacing.isEmpty ? spacing : kit.spacing,
      radii: kit.radii.isEmpty ? radii : kit.radii,
      fontFamily: kit.fontFamily.isEmpty ? fontFamily : kit.fontFamily,
      folders: folders,
      conventions: conventions,
      hardCodedColours: hardCodedColours,
      widgets: [
        for (final w in kit.widgets) w.uses == 0 && scanned[w.name] != null ? CommonWidget(w.name, w.kind, scanned[w.name]!.uses) : w,
        for (final w in widgets) if (!kit.widgets.any((k) => k.name == w.name)) w,
      ],
      scannedFiles: scannedFiles + kit.scannedFiles,
      modules: modules,
      missingModules: missingModules,
      gitUrl: gitUrl,
      gitBranch: gitBranch,
      kit: kit.kit,
    );
  }

  static const empty = DesignProfile(colors: [], type: [], spacing: [], radii: [], fontFamily: '', folders: '', conventions: {}, hardCodedColours: 0, widgets: [], scannedFiles: 0);

  DesignProfile copyWith({List<CommonWidget>? widgets, String? gitUrl, String? gitBranch}) => DesignProfile(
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
        modules: modules,
        missingModules: missingModules,
        gitUrl: gitUrl ?? this.gitUrl,
        gitBranch: gitBranch ?? this.gitBranch,
        kit: kit,
      );

  /// The design to follow, for the plan and the build ('' = nothing to
  /// follow). design_text in the backend writes the same text.
  String toPrompt() {
    if (colors.isEmpty && type.isEmpty && widgets.isEmpty) return '';
    const most = 40;
    String px(num v) => v == v.roundToDouble() ? '${v.round()}' : '$v';
    final byUse = widgets.indexed.toList()..sort((a, b) => a.$2.uses != b.$2.uses ? b.$2.uses.compareTo(a.$2.uses) : a.$1.compareTo(b.$1));
    final reuse = [for (final (_, w) in byUse) if (w.reuse) '${w.name} (${w.kind})'].take(most);
    final avoid = [for (final (_, w) in byUse) if (!w.reuse) w.name].take(most);
    return [
      if (colors.isNotEmpty) 'Colours (use only these): ${colors.take(most).map((c) => '${c.name} ${c.hex}').join(', ')}',
      if (fontFamily.isNotEmpty) 'Font: $fontFamily',
      if (type.isNotEmpty) 'Text sizes: ${type.take(most).map((t) => '${t.name} ${px(t.size)}px').join(', ')}',
      if (spacing.isNotEmpty) 'Spacing scale: ${spacing.take(most).join(', ')} px',
      if (radii.isNotEmpty) 'Corner radius: ${radii.take(most).join(', ')} px',
      if (reuse.isNotEmpty) 'Existing widgets to imitate: ${reuse.join(', ')}',
      if (avoid.isNotEmpty) 'Do not use: ${avoid.join(', ')}',
    ].join('\n');
  }

  Map<String, dynamic> toJson() => {
        'colors': [for (final c in colors) c.toJson()],
        'type': [for (final t in type) t.toJson()],
        'spacing': spacing,
        'radii': radii,
        'font_family': fontFamily,
        'folders': folders,
        'conventions': conventions,
        'hard_coded_colours': hardCodedColours,
        'widgets': [for (final w in widgets) w.toJson()],
        'scanned_files': scannedFiles,
        'modules': modules,
        'missing_modules': missingModules,
        if (gitUrl.isNotEmpty) 'git_url': gitUrl,
        if (gitUrl.isNotEmpty) 'git_branch': gitBranch,
        if (kit.isNotEmpty) 'kit': kit,
      };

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
        modules: _strings(j['modules']),
        missingModules: _strings(j['missing_modules']),
        gitUrl: j['git_url'] as String? ?? '',
        gitBranch: j['git_branch'] as String? ?? '',
        kit: j['kit'] is Map ? Map<String, dynamic>.from(j['kit'] as Map) : const {},
      );
}

// ------------------------------------------------------------------ Chats

class GenStep {
  const GenStep(this.label, {this.done = false, this.waiting = false});
  final String label;
  final bool done;
  final bool waiting; // not started yet
  GenStep finished() => GenStep(label, done: true);
}

/// One tab of a workbook, some pages of a document, or its pictures.
class FilePart {
  const FilePart(this.title, {this.text = '', this.pictures = const [], this.draw});
  final String title;
  final String text;
  final List<Uint8List> pictures; // as found in the file
  final Future<Uint8List?> Function()? draw; // the tab as a picture
}

/// What the model found in one part of a file.
class Finding {
  const Finding(this.title, this.text);
  final String title;
  final String text;
  Map<String, dynamic> toJson() => {'title': title, 'text': text};
}

class ChatMessage {
  const ChatMessage({
    this.id,
    required this.sender,
    required this.text,
    this.revision,
    this.attachments = const [],
    this.steps = const [],
    this.pending = false,
    this.error = false,
    this.plan,
  });
  final String? id; // the server's id (needed to approve a plan)
  final Sender sender;
  final String text;
  final String? revision;
  final List<Attachment> attachments;
  final List<GenStep> steps;
  final bool pending;
  final bool error;
  final DesignPlan? plan; // the AI's plan, waiting for approval or approved

  ChatMessage copyWith({String? id, String? text, String? revision, List<GenStep>? steps, bool? pending, bool? error, DesignPlan? plan}) => ChatMessage(
        id: id ?? this.id,
        sender: sender,
        text: text ?? this.text,
        revision: revision ?? this.revision,
        attachments: attachments,
        steps: steps ?? this.steps,
        pending: pending ?? this.pending,
        error: error ?? this.error,
        plan: plan ?? this.plan,
      );

  ChatMessage withFiles(List<Attachment> files) =>
      ChatMessage(id: id, sender: sender, text: text, revision: revision, attachments: files, steps: steps, pending: pending, error: error, plan: plan);

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'sender': sender.name,
        'text': text,
        if (revision != null) 'revision': revision,
        'attachments': [for (final a in attachments) a.toJson()],
        'steps': [for (final s in steps) s.label],
        if (error) 'error': true,
        if (plan != null) 'plan': plan!.toJson(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        id: j['id']?.toString(),
        sender: _enum(Sender.values, j['sender'], Sender.ai),
        text: j['text'] as String? ?? '',
        revision: j['revision'] as String?,
        attachments: [for (final a in (j['attachments'] as List? ?? const [])) Attachment.fromJson(a as Map<String, dynamic>)],
        steps: [for (final s in _strings(j['steps'])) GenStep(s, done: true)],
        error: j['error'] as bool? ?? false,
        plan: j['plan'] is Map ? DesignPlan.fromJson(Map<String, dynamic>.from(j['plan'] as Map)) : null,
      );
}

// ------------------------------------------------------------- Plan first

/// One question the model asks before designing, with tap-to-pick answers.
class PlanQuestion {
  const PlanQuestion(this.question, [this.options = const []]);
  final String question;
  final List<String> options;

  Map<String, dynamic> toJson() => {'question': question, 'options': options};
  factory PlanQuestion.fromJson(Object? j) => j is Map
      ? PlanQuestion(j['question']?.toString() ?? '', [for (final o in (j['options'] as List? ?? const [])) o.toString()])
      : PlanQuestion(j?.toString() ?? '');
}

class PlanScreen {
  const PlanScreen(this.name, this.purpose, {this.from = ''});
  final String name;
  final String purpose;
  final String from; // the file it comes from
  Map<String, dynamic> toJson() => {'name': name, 'purpose': purpose, if (from.isNotEmpty) 'from': from};
}

enum PlanStatus { waiting, approved }

/// What the model understood before building: nothing is generated until
/// the person approves it (with answers to [questions]).
class DesignPlan {
  const DesignPlan({
    required this.summary,
    this.fromDocs = '',
    this.fromImages = '',
    this.screens = const [],
    this.approach = '',
    this.questions = const [],
    this.status = PlanStatus.waiting,
    this.answers = const [],
    this.findings = const [],
    this.assumptions = const [],
    this.files = const [],
    this.built = const [],
  });
  final List<Finding> files; // with several files: what each one asks for
  final List<int> built; // positions of the screens made before the build stopped
  final List<String> assumptions; // decided by the model, not asked
  final List<Finding> findings; // what each part of the files says
  final String summary;
  final String fromDocs; // what the attached document says
  final String fromImages; // what it saw in the screenshots
  final List<PlanScreen> screens;
  final String approach;
  final List<PlanQuestion> questions;
  final PlanStatus status;
  final List<String> answers; // same order as questions; '' = not answered

  bool get waiting => status == PlanStatus.waiting;
  String get startLabel => built.isEmpty ? 'Start building' : 'Go on';

  DesignPlan approved(List<String> answers) => _with(PlanStatus.approved, answers, findings);
  DesignPlan reopened() => _with(PlanStatus.waiting, const [], findings);
  DesignPlan withFindings(List<Finding> f) => _with(PlanStatus.waiting, const [], f);
  DesignPlan _with(PlanStatus status, List<String> answers, List<Finding> findings) => DesignPlan(
        summary: summary,
        fromDocs: fromDocs,
        fromImages: fromImages,
        screens: screens,
        approach: approach,
        questions: questions,
        status: status,
        answers: answers,
        findings: findings,
        assumptions: assumptions,
        files: files,
        built: built,
      );

  Map<String, dynamic> toJson() => {
        'summary': summary,
        'from_docs': fromDocs,
        'from_images': fromImages,
        'screens': [for (final s in screens) s.toJson()],
        'approach': approach,
        'questions': [for (final q in questions) q.toJson()],
        'status': status.name,
        'answers': answers,
        if (assumptions.isNotEmpty) 'assumptions': assumptions,
        if (files.isNotEmpty) 'files': [for (final f in files) {'name': f.title, 'summary': f.text}],
        if (built.isNotEmpty) 'built': built,
        if (findings.isNotEmpty) 'findings': [for (final f in findings) f.toJson()],
      };

  factory DesignPlan.fromJson(Map<String, dynamic> j) => DesignPlan(
        summary: j['summary']?.toString() ?? '',
        fromDocs: j['from_docs']?.toString() ?? '',
        fromImages: j['from_images']?.toString() ?? '',
        screens: [
          for (final s in (j['screens'] as List? ?? const []))
            if (s is Map) PlanScreen(s['name']?.toString() ?? '', (s['purpose'] ?? s['summary'])?.toString() ?? '', from: s['from']?.toString() ?? ''),
        ],
        approach: j['approach']?.toString() ?? '',
        questions: [for (final q in (j['questions'] as List? ?? const [])) PlanQuestion.fromJson(q)].where((q) => q.question.isNotEmpty).take(6).toList(),
        status: _enum(PlanStatus.values, j['status'], PlanStatus.waiting),
        answers: _strings(j['answers']),
        assumptions: _strings(j['assumptions'] is String ? [j['assumptions']] : j['assumptions'])
            .where((a) => a.trim().isNotEmpty)
            .take(6)
            .map((a) => a.length > 200 ? a.substring(0, 200) : a)
            .toList(),
        files: [for (final f in (j['files'] as List? ?? const [])) if (f is Map) Finding(f['name']?.toString() ?? '', f['summary']?.toString() ?? '')],
        built: [for (final i in (j['built'] as List? ?? const [])) if (i is int) i],
        findings: [for (final f in (j['findings'] as List? ?? const [])) if (f is Map) Finding(f['title']?.toString() ?? '', f['text']?.toString() ?? '')],
      );

  /// What the plan says, to copy it.
  String toText() => [
        for (final f in findings) '${f.title}\n${f.text}',
        summary,
        if (files.isNotEmpty) [for (final f in files) '${f.title}: ${f.text}'].join('\n'),
        if (fromDocs.isNotEmpty) fromDocs,
        if (fromImages.isNotEmpty) fromImages,
        if (screens.isNotEmpty) [for (final (i, s) in screens.indexed) '${i + 1}. ${s.name}${s.purpose.isEmpty ? '' : ' — ${s.purpose}'}${s.from.isEmpty ? '' : ' (from ${s.from})'}'].join('\n'),
        if (approach.isNotEmpty) approach,
        if (assumptions.isNotEmpty) [for (final a in assumptions) '- $a'].join('\n'),
        if (questions.isNotEmpty) [for (final (i, q) in questions.indexed) '${q.question}${i < answers.length && answers[i].trim().isNotEmpty ? ' ${answers[i].trim()}' : ''}'].join('\n'),
      ].join('\n\n');

  /// The agreed plan, written into the build request (same as the backend).
  String toPrompt() {
    final b = StringBuffer('Agreed design plan (follow it):\nSummary: $summary');
    if (fromDocs.isNotEmpty) b.write('\nFrom the document: $fromDocs');
    if (fromImages.isNotEmpty) b.write('\nFrom the screenshots: $fromImages');
    if (screens.isNotEmpty) b.write('\nScreens: ${screens.map((s) => '${s.name}${s.from.isEmpty ? '' : ' (from ${s.from})'} – ${s.purpose}').join('; ')}');
    if (approach.isNotEmpty) b.write('\nApproach: $approach');
    if (assumptions.isNotEmpty) b.write('\nAssumptions: ${assumptions.join('; ')}');
    final qa = [
      for (final (i, q) in questions.indexed)
        if (i < answers.length && answers[i].trim().isNotEmpty) '- ${q.question} → ${answers[i].trim()}',
    ];
    if (qa.isNotEmpty) b.write('\nAnswers to your questions:\n${qa.join('\n')}');
    return b.toString();
  }
}

/// The answer to a request: a plan to approve, or (plan == null) a reply that
/// asks for what is missing. [id] is the server's message id.
typedef PlanReply = ({String? id, DesignPlan? plan, String text});

/// A plan the person approved, sent with the build request.
class PlanApproval {
  const PlanApproval({required this.messageId, required this.plan, required this.originalPrompt, this.originalAttachments = const []});
  final String? messageId; // server mode: the plan message
  final DesignPlan plan; // with answers
  final String originalPrompt; // demo mode: rebuilt into the request
  final List<Attachment> originalAttachments;
}

/// One saved generation. Never overwritten; restoring makes a new one.
class Revision {
  const Revision({required this.id, required this.note, required this.time, required this.html, this.model = '', this.seconds, this.alternative = false, this.size});
  final String id;
  final String note;
  final DateTime time;
  final String html; // the generated prototype ('' while its chat is partial)
  final int? size; // of the HTML, when the HTML itself isn't here yet
  final String model; // which model made it
  final double? seconds; // how long the model took
  final bool alternative;

  Revision replaced() => Revision(id: id, note: note, time: time, html: html, size: size, model: model, seconds: seconds, alternative: true);

  String get diff => '${((size ?? html.length) / 1024).toStringAsFixed(1)} KB${seconds == null ? '' : ' · ${seconds!.toStringAsFixed(0)} s'}${model.isEmpty ? '' : ' · $model'}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'note': note,
        'created_at': time.toIso8601String(),
        'html': html,
        'model': model,
        if (seconds != null) 'seconds': seconds,
        'alternative': alternative,
      };

  factory Revision.fromJson(Map<String, dynamic> j) => Revision(
        id: j['id'].toString(),
        note: j['note'] as String? ?? '',
        time: _date(j['created_at']),
        html: j['html'] as String? ?? '',
        size: j['html'] == null ? (j['size'] as num?)?.toInt() : null,
        model: j['model'] as String? ?? '',
        seconds: (j['seconds'] as num?)?.toDouble(),
        alternative: j['alternative'] as bool? ?? false,
      );
}

/// The Flutter code of one screen, made from its HTML. Kept on this device.
class FlutterCode {
  const FlutterCode({required this.revisionId, required this.code, required this.fileName, this.model = '', this.seconds, this.htmlSize = 0, required this.time});
  final String revisionId;
  final String code; // one Dart file
  final String fileName;
  final String model; // which model wrote it
  final double? seconds;
  final int htmlSize; // of the screen it was made from; another size = another screen
  final DateTime time;

  FlutterCode withHtmlSize(int size) => FlutterCode(revisionId: revisionId, code: code, fileName: fileName, model: model, seconds: seconds, htmlSize: size, time: time);

  Map<String, dynamic> toJson() => {'revision': revisionId, 'code': code, 'file_name': fileName, 'model': model, if (seconds != null) 'seconds': seconds, 'html_size': htmlSize, 'at': time.toIso8601String()};

  factory FlutterCode.fromJson(Map<String, dynamic> j) => FlutterCode(
        revisionId: j['revision'].toString(),
        code: j['code'] as String? ?? '',
        fileName: j['file_name'] as String? ?? 'screen.dart',
        model: j['model'] as String? ?? '',
        seconds: (j['seconds'] as num?)?.toDouble(),
        htmlSize: (j['html_size'] as num?)?.toInt() ?? 0,
        time: DateTime.tryParse(j['at']?.toString() ?? '') ?? DateTime.now(),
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
    this.styleId,
    this.styleName = '',
    this.styleRemoved = false,
    this.partial = false,
  });
  /// The revisions are listed, but their HTML hasn't been fetched yet.
  final bool partial;
  final String id;
  final String title;
  final String? projectId; // null = no reference project
  final String? styleId; // a shared style instead of a project (null = none)
  final String styleName;
  final bool styleRemoved; // its style was deleted: generates with no reference
  final InputKind input;
  final DateTime updated;
  final List<ChatMessage> messages;
  final List<Revision> revisions;
  final bool archived;

  /// The newest screen that wasn't replaced by editing a message.
  Revision? get current => revisions.where((r) => !r.alternative).lastOrNull ?? revisions.lastOrNull;
  String get lastLine => messages.isEmpty ? '' : '${messages.last.sender == Sender.user ? 'You' : 'AI'}: ${messages.last.text}';

  Chat copyWith({String? title, DateTime? updated, List<ChatMessage>? messages, List<Revision>? revisions, bool? archived, bool? partial, bool? styleRemoved}) => Chat(
        partial: partial ?? this.partial,
        id: id,
        title: title ?? this.title,
        projectId: projectId,
        input: input,
        updated: updated ?? this.updated,
        messages: messages ?? this.messages,
        revisions: revisions ?? this.revisions,
        archived: archived ?? this.archived,
        styleId: styleId,
        styleName: styleName,
        styleRemoved: styleRemoved ?? this.styleRemoved,
      );

  /// The same chat following a project, a shared style, or (both null) nothing.
  Chat withReference({String? projectId, String? styleId, String styleName = ''}) => Chat(
        partial: partial,
        id: id,
        title: title,
        projectId: projectId,
        input: input,
        updated: updated,
        messages: messages,
        revisions: revisions,
        archived: archived,
        styleId: styleId,
        styleName: styleName,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'project_id': projectId,
        'input': input.name,
        'updated_at': updated.toIso8601String(),
        'messages': [for (final m in messages) m.toJson()],
        'revisions': [for (final r in revisions) r.toJson()],
        'archived': archived,
        if (styleId != null) 'style_id': styleId,
      };

  factory Chat.fromJson(Map<String, dynamic> j) => Chat(
        id: j['id'].toString(),
        title: j['title'] as String? ?? 'Untitled',
        projectId: j['project_id']?.toString(),
        input: _enum(InputKind.values, j['input'], InputKind.prompt),
        updated: _date(j['updated_at']),
        messages: [for (final m in (j['messages'] as List? ?? const [])) ChatMessage.fromJson(m as Map<String, dynamic>)],
        revisions: [for (final r in (j['revisions'] as List? ?? const [])) Revision.fromJson(r as Map<String, dynamic>)],
        archived: j['archived'] as bool? ?? false,
        styleId: j['style_id']?.toString(),
        styleName: j['style_name'] as String? ?? '',
        styleRemoved: j['style_removed'] as bool? ?? false,
        partial: j['partial'] == true && (j['revisions'] as List? ?? const []).isNotEmpty,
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

/// What the model found in an SRS / BRD document.
class SrsAnalysis {
  const SrsAnalysis({required this.document, required this.screens, required this.questions, required this.summary});
  final Attachment document;
  final List<SrsScreen> screens;
  final List<String> questions; // things the document doesn't say
  final String summary;

  SrsAnalysis copyWith({List<SrsScreen>? screens}) =>
      SrsAnalysis(document: document, screens: screens ?? this.screens, questions: questions, summary: summary);
}

/// Progress events while the AI generates a screen.
/// How far the server is with a chat. [screens] of an approved plan;
/// [revision]: the page with the finished ones, when it has new ones.
typedef WorkProgress = ({bool building, List<({String name, String state})> screens, Revision? revision});

class GenerationEvent {
  const GenerationEvent.step(this.step)
      : revision = null,
        reply = null,
        received = null;
  const GenerationEvent.progress(int this.received)
      : step = null,
        revision = null,
        reply = null;
  /// [revision] is null when the model answered without new HTML
  /// (e.g. a question about the screen).
  const GenerationEvent.done({this.revision, required String this.reply})
      : step = null,
        received = null;
  final String? step;
  final int? received; // characters streamed so far
  final Revision? revision;
  final String? reply;
  bool get isDone => reply != null;
}

// -------------------------------------------------------- AI model provider

/// Which kind of server hosts the model. All speak the OpenAI-compatible
/// API (`/v1/chat/completions`, `/v1/models`); the kind only sets defaults.
///
/// The last three are not servers of ours but services outside the company.
/// They have a fixed address, and work only when a super admin allows them.
enum LlmKind { vllm, ollama, lmStudio, llamaCpp, openAiCompatible, gemini, geminiCloud, claude, openAiCloud }

extension LlmKindX on LlmKind {
  String get label => switch (this) {
        LlmKind.vllm => 'vLLM (NJ server)',
        LlmKind.ollama => 'Ollama',
        LlmKind.lmStudio => 'LM Studio',
        LlmKind.llamaCpp => 'llama.cpp server',
        LlmKind.openAiCompatible => 'Custom on-prem server',
        LlmKind.gemini => 'Google Gemini',
        LlmKind.geminiCloud => 'Gemini on Google Cloud',
        LlmKind.claude => 'Anthropic Claude',
        LlmKind.openAiCloud => 'OpenAI (Codex)',
      };
  String get defaultBaseUrl => switch (this) {
        LlmKind.vllm => 'http://[server-ip]:8000/v1',
        LlmKind.ollama => 'http://localhost:11434/v1',
        LlmKind.lmStudio => 'http://localhost:1234/v1',
        LlmKind.llamaCpp => 'http://localhost:8080/v1',
        LlmKind.openAiCompatible => 'http://',
        LlmKind.gemini => 'https://generativelanguage.googleapis.com/v1beta/openai',
        LlmKind.geminiCloud => 'https://aiplatform.googleapis.com',
        LlmKind.claude => 'https://api.anthropic.com',
        LlmKind.openAiCloud => 'https://api.openai.com/v1',
      };
  bool get needsKeyByDefault => this == LlmKind.vllm || this == LlmKind.openAiCompatible || isOutside;

  /// Who gets the prompts and files; null for a server of the company.
  String? get outsideCompany => switch (this) { LlmKind.gemini || LlmKind.geminiCloud => 'Google', LlmKind.claude => 'Anthropic', LlmKind.openAiCloud => 'OpenAI', _ => null };
  bool get isOutside => outsideCompany != null;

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
    this.editable = true,
    this.personal = false,
    this.googlePcSignIn = false,
    this.project = '',
    this.location = 'global',
    this.copyKeyFrom,
  });

  final bool editable; // false: shared, looked after by an admin
  final bool personal; // only I can see and use it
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
  // Gemini on Google Cloud. Its [apiKey] is the text of a service account file, unless:
  final bool googlePcSignIn; // the sign-in of the computer that runs the server is used
  final String project; // then the project has to be named
  final String location;
  final String? copyKeyFrom; // the saved model whose key a new one uses too

  /// The names in [model]: several, separated by commas, are several models.
  List<String> get modelNames => {for (final m in model.split(',')) if (m.trim().isNotEmpty) m.trim()}.toList();

  bool get isNew => id.isEmpty;

  static LlmProvider blank(LlmKind kind) => LlmProvider(
        id: '',
        name: kind == LlmKind.vllm ? 'Qwen on NJ server' : kind.label,
        kind: kind,
        baseUrl: kind.defaultBaseUrl,
        model: '', // which ones there are, only the server or the key can say
        // Ollama really reserves it; more won't fit a small GPU. The outside ones can take more, but it costs more too.
        contextWindow: kind.isOutside ? 200000 : kind == LlmKind.ollama ? 16384 : 32768,
        maxOutputTokens: kind.isOutside ? 32000 : 8192, // their thinking counts too
        timeoutSeconds: kind.isOutside ? 900 : 180,
        vision: true, // most current Qwen models read images; turn off if yours can't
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
    bool? editable,
    bool? googlePcSignIn,
    String? project,
    String? location,
    String? copyKeyFrom,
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
        editable: editable ?? this.editable,
        personal: personal,
        googlePcSignIn: googlePcSignIn ?? this.googlePcSignIn,
        project: project ?? this.project,
        location: location ?? this.location,
        copyKeyFrom: copyKeyFrom ?? this.copyKeyFrom,
      );
  static const _keep = Object();

  /// Sent to the backend. The key goes only when the user typed one.
  /// [includeId] is for saving on this device.
  Map<String, dynamic> toJson({bool includeId = false}) => {
        if (includeId) 'id': id,
        if (includeId) 'has_api_key': hasApiKey,
        if (includeId && lastTest != null) 'last_test': lastTest!.toJson(),
        'name': name,
        'kind': kind.name,
        'base_url': baseUrl,
        'model': model,
        if (apiKey != null) 'api_key': apiKey,
        if (!includeId && copyKeyFrom != null) 'copy_key_from': copyKeyFrom,
        if (kind == LlmKind.geminiCloud) ...{'google_sign_in': googlePcSignIn ? 'pc' : 'file', 'project': project, 'location': location},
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
      editable: j['editable'] as bool? ?? true,
      personal: j['personal'] as bool? ?? false,
      googlePcSignIn: j['google_sign_in'] == 'pc',
      project: j['project'] as String? ?? '',
      location: j['location'] as String? ?? 'global',
      lastTest: j['last_test'] is Map ? LlmTestResult.fromJson(j['last_test'] as Map<String, dynamic>) : null,
    );
  }
}

/// The Google Cloud sign-in of the computer that runs the Studio server.
class GoogleSignIn {
  const GoogleSignIn({this.installed = false, this.busy = false, this.signedIn = false, this.error = '', this.projects = const []});
  final bool installed; // gcloud, Google's own tool
  final bool busy; // somebody is on Google's page now
  final bool signedIn;
  final String error;
  final List<({String id, String name})> projects;

  factory GoogleSignIn.fromJson(Map<String, dynamic> j) => GoogleSignIn(
        installed: j['installed'] as bool? ?? false,
        busy: j['busy'] as bool? ?? false,
        signedIn: j['signed_in'] as bool? ?? false,
        error: j['error'] as String? ?? '',
        projects: [for (final p in j['projects'] as List? ?? const []) if (p is Map) (id: '${p['id']}', name: '${p['name']}')],
      );
}

class LlmTestResult {
  const LlmTestResult({required this.ok, required this.message, this.latencyMs, this.models = const [], this.modelFound = false, required this.at});
  final bool ok;
  final String message;
  final int? latencyMs;
  final List<String> models; // what the server says it serves
  final bool modelFound;
  final DateTime at;

  Map<String, dynamic> toJson() => {'ok': ok, 'message': message, 'latency_ms': latencyMs, 'models': models, 'model_found': modelFound, 'at': at.toIso8601String()};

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
  const LlmSettings({required this.providers, this.activeId, this.outsideAllowed});
  final List<LlmProvider> providers;
  final String? activeId;

  /// May Gemini, Claude and OpenAI be used? null: not possible, as there is no server.
  final bool? outsideAllowed;
  LlmSettings copyWith({List<LlmProvider>? providers, String? activeId}) => LlmSettings(providers: providers ?? this.providers, activeId: activeId ?? this.activeId, outsideAllowed: outsideAllowed);
  LlmProvider? get active => providers.where((p) => p.id == activeId).firstOrNull;
}


// ---------------------------------------------------------- Collaboration

/// Who can see a published style.
enum StyleVisibility { private, everyone }

/// A reference project's look, published so colleagues can build with it.
class DesignStyle {
  const DesignStyle({
    required this.id,
    required this.name,
    this.description = '',
    required this.ownerId,
    this.ownerName = '',
    this.sourceProjectId,
    required this.profile,
    this.version = 1,
    this.visibility = StyleVisibility.private,
    this.isOfficial = false,
    this.useCount = 0,
    required this.updated,
  });
  final String id;
  final String name;
  final String description;
  final String ownerId;
  final String ownerName;
  final String? sourceProjectId;
  final DesignProfile profile;
  final int version; // goes up when the profile changes
  final StyleVisibility visibility;
  final bool isOfficial; // marked by an admin; listed first
  final int useCount; // chats built on it
  final DateTime updated;

  factory DesignStyle.fromJson(Map<String, dynamic> j) => DesignStyle(
        id: j['id'].toString(),
        name: j['name'] as String? ?? '',
        description: j['description'] as String? ?? '',
        ownerId: j['owner_id']?.toString() ?? '',
        ownerName: j['owner_name'] as String? ?? '',
        sourceProjectId: j['source_project_id']?.toString(),
        profile: j['profile'] is Map ? DesignProfile.fromJson(Map<String, dynamic>.from(j['profile'] as Map)) : DesignProfile.empty,
        version: (j['version'] as num?)?.toInt() ?? 1,
        visibility: _enum(StyleVisibility.values, j['visibility'], StyleVisibility.private),
        isOfficial: j['is_official'] as bool? ?? false,
        useCount: (j['use_count'] as num?)?.toInt() ?? 0,
        updated: _date(j['updated_at']),
      );
}

/// What a colleague may do with a shared chat. [owner] is never stored on a
/// share; it is how the owner's own access is reported.
enum SharePermission {
  view('Can view'),
  comment('Can comment'),
  owner('Owner');

  const SharePermission(this.label);
  final String label;
}

/// One colleague a chat is shared with.
class ChatShare {
  const ChatShare({required this.id, required this.userId, required this.email, required this.name, required this.permission});
  final String id;
  final String userId;
  final String email;
  final String name;
  final SharePermission permission;

  factory ChatShare.fromJson(Map<String, dynamic> j) => ChatShare(
        id: j['id'].toString(),
        userId: j['user_id']?.toString() ?? '',
        email: j['email'] as String? ?? '',
        name: j['name'] as String? ?? '',
        permission: _enum(SharePermission.values, j['permission'], SharePermission.view),
      );
}

/// A chat someone shared with me, and what I may do with it.
class SharedChat {
  const SharedChat({required this.chat, required this.permission, required this.ownerName, this.ownerEmail = ''});
  final Chat chat;
  final SharePermission permission;
  final String ownerName;
  final String ownerEmail;

  bool get canComment => permission != SharePermission.view;

  factory SharedChat.fromJson(Map<String, dynamic> j) => SharedChat(
        chat: Chat.fromJson(j),
        permission: _enum(SharePermission.values, j['permission'], SharePermission.view),
        ownerName: j['owner_name'] as String? ?? '',
        ownerEmail: j['owner_email'] as String? ?? '',
      );
}

/// Feedback on a chat, pinned to a revision and, optionally, to a spot on
/// the preview ([x] and [y] are 0–1 of its width and height).
class ChatComment {
  const ChatComment({
    required this.id,
    required this.chatId,
    this.revision,
    this.parentId,
    required this.authorId,
    required this.authorName,
    required this.body,
    this.x,
    this.y,
    this.resolved = false,
    required this.created,
  });
  final String id;
  final String chatId;
  final String? revision;
  final String? parentId; // a reply
  final String authorId;
  final String authorName;
  final String body;
  final double? x;
  final double? y;
  final bool resolved;
  final DateTime created;

  bool get pinned => x != null && y != null;

  factory ChatComment.fromJson(Map<String, dynamic> j) => ChatComment(
        id: j['id'].toString(),
        chatId: j['chat_id']?.toString() ?? '',
        revision: j['revision']?.toString(),
        parentId: j['parent_id']?.toString(),
        authorId: j['author_id']?.toString() ?? '',
        authorName: j['author_name'] as String? ?? '',
        body: j['body'] as String? ?? '',
        x: (j['x'] as num?)?.toDouble(),
        y: (j['y'] as num?)?.toDouble(),
        resolved: j['resolved'] as bool? ?? false,
        created: _date(j['created_at']),
      );
}

/// Someone's yes to one version of the screens.
class Approval {
  const Approval({required this.revision, required this.name, required this.mine, required this.at});
  final String revision;
  final String name;
  final bool mine;
  final DateTime at;

  factory Approval.fromJson(Map<String, dynamic> j) =>
      Approval(revision: j['revision']?.toString() ?? '', name: j['name'] as String? ?? '', mine: j['mine'] as bool? ?? false, at: _date(j['at']));
}

/// Joins a chat's open comments into one change request for the model.
String commentsToPrompt(List<ChatComment> open) {
  final b = StringBuffer('Make these changes from review comments:\n');
  for (final (i, cm) in open.indexed) {
    final where = cm.pinned ? ' (near ${(cm.x! * 100).round()}% across, ${(cm.y! * 100).round()}% down)' : '';
    b.writeln('${i + 1}. ${cm.body.trim()}$where');
  }
  b.write('Keep everything else the same.');
  return b.toString();
}
