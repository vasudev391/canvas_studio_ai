import '../../core/network/api_client.dart';
import '../models/models.dart';
import 'admin_data_source.dart';

/// The backend's admin API (backend/app/routers/admin.py). The server checks
/// the role on every call and writes the audit log.
class HttpAdminDataSource implements AdminDataSource {
  HttpAdminDataSource(this._api);
  final ApiClient _api;

  @override
  bool get isLocal => false;

  List<Map<String, dynamic>> _items(dynamic body) => [for (final e in (body is Map ? body['items'] : body) as List? ?? const []) e as Map<String, dynamic>];

  @override
  Future<AdminOverview> overview({int days = 30}) async =>
      AdminOverview.fromJson(await _api.get('/api/admin/overview', query: {'days': '$days'}) as Map<String, dynamic>);

  @override
  Future<List<AdminUser>> users({AccountStatus? status, String query = ''}) async {
    final all = <AdminUser>[];
    for (var page = 1;; page++) {
      final body = await _api.get('/api/admin/users', query: {if (status != null) 'status': status.name, if (query.trim().isNotEmpty) 'q': query.trim(), 'size': '100', 'page': '$page'});
      final items = _items(body);
      all.addAll(items.map(AdminUser.fromJson));
      if (items.isEmpty || all.length >= ((body as Map)['total'] as num? ?? 0)) return all;
    }
  }

  @override
  Future<AdminUserDetail> user(String id) async {
    final j = await _api.get('/api/admin/users/$id') as Map<String, dynamic>;
    return AdminUserDetail(user: AdminUser.fromJson(j), limit: UserLimit.fromJson(j['limits'] as Map<String, dynamic>? ?? const {}));
  }

  @override
  Future<String?> addUser({required String name, required String email, String department = '', Role role = Role.user, String password = ''}) async =>
      (await _api.post('/api/admin/users', body: {'name': name, 'email': email, 'department': department, 'role': role.json, 'password': password}) as Map)['temp_password'] as String?;

  Future<AdminUser> _post(String path) async => AdminUser.fromJson(await _api.post(path) as Map<String, dynamic>);

  @override
  Future<AdminUser> approve(String id) => _post('/api/admin/users/$id/approve');

  @override
  Future<AdminUser> reject(String id) => _post('/api/admin/users/$id/reject');

  @override
  Future<AdminUser> setEnabled(String id, bool enabled) => _post('/api/admin/users/$id/${enabled ? 'enable' : 'disable'}');

  @override
  Future<AdminUser> updateUser(String id, {Role? role, String? name, String? department}) async => AdminUser.fromJson(
      await _api.patch('/api/admin/users/$id', body: {if (role != null) 'role': role.json, if (name != null) 'name': name, if (department != null) 'department': department})
          as Map<String, dynamic>);

  @override
  Future<String> resetPassword(String id) async => (await _api.post('/api/admin/users/$id/reset-password') as Map)['temp_password'] as String;

  @override
  Future<void> setLimit(String id, {int? monthly, int? daily}) => _api.put('/api/admin/users/$id/limits', body: {'monthly_override': monthly, 'daily_override': daily});

  @override
  Future<void> addTopUp(String id, int extra, {String reason = ''}) => _api.post('/api/admin/users/$id/topups', body: {'extra_generations': extra, 'reason': reason});

  @override
  Future<void> resetToday(String id) => _api.post('/api/admin/users/$id/reset-today');

  @override
  Future<List<Chat>> userChats(String id) async => [for (final j in _items(await _api.get('/api/admin/users/$id/chats', query: {'size': '100'}))) Chat.fromJson(j)];

  @override
  Future<List<LoginRecord>> userLogins(String id) async => [for (final j in _items(await _api.get('/api/admin/users/$id/logins'))) LoginRecord.fromJson(j)];

  @override
  Future<List<PromptRow>> prompts({String query = '', String? userId}) async => [
        for (final j in _items(await _api.get('/api/admin/prompts', query: {if (query.trim().isNotEmpty) 'q': query.trim(), if (userId != null) 'user': userId, 'size': '100'})))
          PromptRow.fromJson(j),
      ];

  @override
  Future<List<AdminProject>> projects() async => [for (final j in _items(await _api.get('/api/admin/projects', query: {'size': '100'}))) AdminProject.fromJson(j)];

  @override
  Future<List<AdminDesign>> designs() async => [for (final j in _items(await _api.get('/api/admin/designs', query: {'size': '48'}))) AdminDesign.fromJson(j)];

  @override
  Future<List<AuditEntry>> audit({String? action}) async =>
      [for (final j in _items(await _api.get('/api/admin/audit', query: {if (action != null) 'action': action, 'size': '100'}))) AuditEntry.fromJson(j)];

  @override
  Future<List<AppError>> errors({required bool fixed}) async =>
      [for (final j in _items(await _api.get('/api/admin/errors', query: {'status': fixed ? 'fixed' : 'open'}))) AppError.fromJson(j)];

  @override
  Future<void> setErrorFixed(String id, bool fixed) => _api.patch('/api/admin/errors/$id', body: {'status': fixed ? 'fixed' : 'open'});

  @override
  Future<String> errorReport() async => (await _api.get('/api/admin/errors/report') as Map)['text'] as String;

  /// Settings + the default plan, merged into one object for the screens.
  @override
  Future<AppSettingsData> settings() async {
    final s = await _api.get('/api/admin/settings') as Map<String, dynamic>;
    final plans = await _api.get('/api/admin/plans') as List;
    final plan = plans.cast<Map<String, dynamic>>().firstWhere((p) => p['is_default'] == true, orElse: () => const {});
    return AppSettingsData.fromJson({
      ...s,
      'monthly': plan['monthly_generations'],
      'daily': plan['daily_generations'],
      'max_upload_mb': plan['max_upload_mb'],
    });
  }

  @override
  Future<AppSettingsData> saveSettings(AppSettingsData s) async {
    final before = await settings();
    final plans = (await _api.get('/api/admin/plans') as List).cast<Map<String, dynamic>>();
    final updated = [
      for (final p in plans)
        p['is_default'] == true ? {...p, 'monthly_generations': s.monthly, 'daily_generations': s.daily, 'max_upload_mb': s.maxUploadMb} : p,
    ];
    await _api.put('/api/admin/plans', body: updated);
    if (s.signupOpen != before.signupOpen || s.allowedDomains.join(',') != before.allowedDomains.join(',') || s.retentionDays != before.retentionDays) {
      await _api.put('/api/admin/settings', body: {'signup_open': s.signupOpen, 'allowed_domains': s.allowedDomains, 'retention_days': s.retentionDays});
    }
    if (s.outsideModels != before.outsideModels) await _api.put('/api/admin/settings', body: {'outside_models': s.outsideModels});
    return settings();
  }
}
