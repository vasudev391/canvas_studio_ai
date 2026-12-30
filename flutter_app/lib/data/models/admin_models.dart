import 'models.dart';

/// Accounts, usage and the admin panel. JSON keys match the backend
/// (backend/app/routers/admin.py) and the device store in local mode.

enum Role {
  user('user', 'User'),
  admin('admin', 'Admin'),
  superAdmin('super_admin', 'Super admin');

  const Role(this.json, this.label);
  final String json;
  final String label;

  bool get isAdmin => this != Role.user;

  static Role parse(Object? v) => Role.values.firstWhere((r) => r.json == v, orElse: () => Role.user);
}

enum AccountStatus {
  pending('Pending'),
  active('Active'),
  disabled('Disabled'),
  rejected('Rejected');

  const AccountStatus(this.label);
  final String label;

  static AccountStatus parse(Object? v) => AccountStatus.values.firstWhere((s) => s.name == v, orElse: () => AccountStatus.active);
}

DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
int _int(Object? v) => (v as num?)?.toInt() ?? 0;

/// Generations used and allowed (spec §7). Over the limit, no model call.
class UsageSummary {
  const UsageSummary({required this.monthUsed, required this.monthLimit, required this.dayUsed, required this.dayLimit});
  final int monthUsed;
  final int monthLimit;
  final int dayUsed;
  final int dayLimit;

  bool get monthFull => monthUsed >= monthLimit;
  bool get dayFull => dayUsed >= dayLimit;
  bool get full => monthFull || dayFull;
  double get monthRatio => monthLimit <= 0 ? 1 : (monthUsed / monthLimit).clamp(0, 1).toDouble();

  /// The sentence shown when someone is over a limit (same as the backend's 429).
  String? get blockedMessage => monthFull
      ? "You've used $monthUsed of $monthLimit generations this month. Ask an admin for more."
      : dayFull
          ? "You've used $dayUsed of $dayLimit generations today. Ask an admin for more."
          : null;

  String get meter => '$monthUsed / $monthLimit this month · $dayUsed / $dayLimit today';

  factory UsageSummary.fromJson(Map<String, dynamic> j) =>
      UsageSummary(monthUsed: _int(j['month_used']), monthLimit: _int(j['month_limit']), dayUsed: _int(j['day_used']), dayLimit: _int(j['day_limit']));
}

/// A row in the admin's user list.
class AdminUser {
  const AdminUser({required this.profile, required this.usage, this.lastActive, this.lastLogin, this.created, this.reason = ''});
  final UserProfile profile;
  final UsageSummary usage;
  final DateTime? lastActive;
  final DateTime? lastLogin;
  final DateTime? created;
  final String reason;

  String get id => profile.id;

  factory AdminUser.fromJson(Map<String, dynamic> j) => AdminUser(
        profile: UserProfile.fromJson(j),
        usage: UsageSummary.fromJson(j),
        lastActive: _time(j['last_active_at']),
        lastLogin: _time(j['last_login_at']),
        created: _time(j['created_at']),
        reason: j['reason'] as String? ?? '',
      );
}

/// A person's own limits; null = the default plan.
class UserLimit {
  const UserLimit({this.monthly, this.daily, this.topUp = 0});
  final int? monthly;
  final int? daily;
  final int topUp; // extra generations this month

  factory UserLimit.fromJson(Map<String, dynamic> j) => UserLimit(
        monthly: (j['monthly_override'] as num?)?.toInt(),
        daily: (j['daily_override'] as num?)?.toInt(),
        topUp: [for (final t in (j['topups'] as List? ?? const [])) _int((t as Map)['extra_generations'])].fold(0, (a, b) => a + b),
      );
}

class AdminUserDetail {
  const AdminUserDetail({required this.user, required this.limit});
  final AdminUser user;
  final UserLimit limit;
}

class LoginRecord {
  const LoginRecord({required this.time, required this.success, required this.reason});
  final DateTime time;
  final bool success;
  final String reason;

  factory LoginRecord.fromJson(Map<String, dynamic> j) =>
      LoginRecord(time: _time(j['created_at']) ?? DateTime.now(), success: j['success'] as bool? ?? false, reason: j['reason'] as String? ?? '');
}

class PromptRow {
  const PromptRow({required this.text, required this.time, required this.chatId, required this.chatTitle, required this.userId, required this.userName, required this.userEmail});
  final String text;
  final DateTime time;
  final String chatId;
  final String chatTitle;
  final String userId;
  final String userName;
  final String userEmail;

  factory PromptRow.fromJson(Map<String, dynamic> j) => PromptRow(
        text: j['text'] as String? ?? '',
        time: _time(j['created_at']) ?? DateTime.now(),
        chatId: j['chat_id']?.toString() ?? '',
        chatTitle: j['chat_title'] as String? ?? '',
        userId: j['user_id']?.toString() ?? '',
        userName: j['user_name'] as String? ?? '',
        userEmail: j['user_email'] as String? ?? '',
      );
}

/// The latest generated screen of one chat.
class AdminDesign {
  const AdminDesign({required this.chatId, required this.chatTitle, required this.userEmail, required this.label, required this.html, required this.time, this.model = ''});
  final String chatId;
  final String chatTitle;
  final String userEmail;
  final String label;
  final String html;
  final DateTime time;
  final String model;

  factory AdminDesign.fromJson(Map<String, dynamic> j) => AdminDesign(
        chatId: j['chat_id']?.toString() ?? '',
        chatTitle: j['chat_title'] as String? ?? '',
        userEmail: j['user_email'] as String? ?? '',
        label: j['label'] as String? ?? '',
        html: j['html'] as String? ?? '',
        time: _time(j['created_at']) ?? DateTime.now(),
        model: j['model'] as String? ?? '',
      );
}

class AdminProject {
  const AdminProject({required this.project, required this.ownerEmail});
  final ReferenceProject project;
  final String ownerEmail;

  factory AdminProject.fromJson(Map<String, dynamic> j) => AdminProject(project: ReferenceProject.fromJson(j), ownerEmail: j['owner_email'] as String? ?? '');
}

class AuditEntry {
  const AuditEntry({required this.action, required this.actor, required this.target, required this.time, this.detail = ''});
  final String action; // e.g. user.approve
  final String actor; // email
  final String target; // email or name
  final DateTime time;
  final String detail;

  factory AuditEntry.fromJson(Map<String, dynamic> j) {
    final after = j['after'];
    return AuditEntry(
      action: j['action'] as String? ?? '',
      actor: j['actor_email'] as String? ?? '',
      target: (j['target_label'] as String?)?.isNotEmpty == true ? j['target_label'] as String : j['target_type'] as String? ?? '',
      time: _time(j['created_at']) ?? DateTime.now(),
      detail: after is Map && after.isNotEmpty ? after.entries.map((e) => '${e.key}: ${e.value}').join(' · ') : '',
    );
  }
}

/// One bug in Admin → Errors, however often it happened.
class AppError {
  const AppError({
    required this.id, required this.ref, required this.source, required this.kind, required this.message, required this.stack, required this.place,
    required this.client, required this.count, required this.users, required this.fixed, required this.cameBack, required this.firstSeen, required this.lastSeen,
  });
  final String id;
  final String ref; // the short code shown to the user
  final String source; // app | server | model
  final String kind;
  final String message;
  final String stack;
  final String place; // screen or API route
  final String client; // browser
  final int count;
  final int users;
  final bool fixed;
  final bool cameBack;
  final DateTime firstSeen;
  final DateTime lastSeen;

  String get sourceLabel => switch (source) { 'app' => 'App', 'model' => 'AI model', _ => 'Server' };

  factory AppError.fromJson(Map<String, dynamic> j) => AppError(
        id: j['id'] as String,
        ref: j['ref'] as String? ?? '',
        source: j['source'] as String? ?? '',
        kind: j['kind'] as String? ?? '',
        message: j['message'] as String? ?? '',
        stack: j['stack'] as String? ?? '',
        place: j['place'] as String? ?? '',
        client: j['client'] as String? ?? '',
        count: j['count'] as int? ?? 0,
        users: j['users'] as int? ?? 0,
        fixed: j['status'] == 'fixed',
        cameBack: j['came_back'] == true,
        firstSeen: _time(j['first_seen']) ?? DateTime.now(),
        lastSeen: _time(j['last_seen']) ?? DateTime.now(),
      );
}

class DayCount {
  const DayCount(this.date, this.count);
  final DateTime date;
  final int count;
}

class NamedCount {
  const NamedCount(this.name, this.count, {this.detail = ''});
  final String name;
  final int count;
  final String detail;
}

class AdminOverview {
  const AdminOverview({
    required this.activeToday,
    required this.activeMonth,
    required this.gensToday,
    required this.gensMonth,
    required this.successRate,
    required this.avgSeconds,
    required this.pending,
    required this.usersTotal,
    required this.daily,
    required this.topUsers,
    required this.topModels,
    required this.recentFailures,
  });
  final int activeToday;
  final int activeMonth;
  final int gensToday;
  final int gensMonth;
  final double? successRate; // 0..1, null when nothing ran
  final double? avgSeconds;
  final int pending;
  final int usersTotal;
  final List<DayCount> daily;
  final List<NamedCount> topUsers;
  final List<NamedCount> topModels;
  final List<NamedCount> recentFailures; // name = person, detail = error

  factory AdminOverview.fromJson(Map<String, dynamic> j) => AdminOverview(
        activeToday: _int(j['active_today']),
        activeMonth: _int(j['active_month']),
        gensToday: _int(j['gens_today']),
        gensMonth: _int(j['gens_month']),
        successRate: (j['success_rate'] as num?)?.toDouble(),
        avgSeconds: (j['avg_seconds'] as num?)?.toDouble(),
        pending: _int(j['pending']),
        usersTotal: _int(j['users_total']),
        daily: [for (final d in (j['daily'] as List? ?? const [])) DayCount(DateTime.parse((d as Map)['date'] as String), _int(d['count']))],
        topUsers: [for (final u in (j['top_users'] as List? ?? const [])) NamedCount((u as Map)['name'] as String? ?? '', _int(u['count']), detail: u['email'] as String? ?? '')],
        topModels: [for (final m in (j['top_models'] as List? ?? const [])) NamedCount((m as Map)['model'] as String? ?? '', _int(m['count']), detail: '${m['failed'] ?? 0} failed · ${m['avg_seconds'] ?? '—'} s')],
        recentFailures: [for (final f in (j['recent_failures'] as List? ?? const [])) NamedCount((f as Map)['user_email'] as String? ?? '', 0, detail: f['error'] as String? ?? '')],
      );
}

/// Default plan and sign-up settings (Usage & limits, Settings screens).
class AppSettingsData {
  const AppSettingsData({this.signupOpen = true, this.allowedDomains = const [], this.retentionDays = 180, this.monthly = 100, this.daily = 20, this.maxUploadMb = 25, this.outsideModels = false});
  final bool outsideModels; // Gemini, Claude and OpenAI may be used
  final bool signupOpen;
  final List<String> allowedDomains;
  final int retentionDays;
  final int monthly;
  final int daily;
  final int maxUploadMb;

  AppSettingsData copyWith({bool? signupOpen, List<String>? allowedDomains, int? retentionDays, int? monthly, int? daily, int? maxUploadMb, bool? outsideModels}) => AppSettingsData(
        outsideModels: outsideModels ?? this.outsideModels,
        signupOpen: signupOpen ?? this.signupOpen,
        allowedDomains: allowedDomains ?? this.allowedDomains,
        retentionDays: retentionDays ?? this.retentionDays,
        monthly: monthly ?? this.monthly,
        daily: daily ?? this.daily,
        maxUploadMb: maxUploadMb ?? this.maxUploadMb,
      );

  Map<String, dynamic> toJson() => {
        'outside_models': outsideModels,
        'signup_open': signupOpen,
        'allowed_domains': allowedDomains,
        'retention_days': retentionDays,
        'monthly': monthly,
        'daily': daily,
        'max_upload_mb': maxUploadMb,
      };

  factory AppSettingsData.fromJson(Map<String, dynamic> j) => AppSettingsData(
        outsideModels: j['outside_models'] as bool? ?? false,
        signupOpen: j['signup_open'] as bool? ?? true,
        allowedDomains: [for (final d in (j['allowed_domains'] as List? ?? const [])) d.toString()],
        retentionDays: (j['retention_days'] as num?)?.toInt() ?? 180,
        monthly: (j['monthly'] as num?)?.toInt() ?? 100,
        daily: (j['daily'] as num?)?.toInt() ?? 20,
        maxUploadMb: (j['max_upload_mb'] as num?)?.toInt() ?? 25,
      );
}
