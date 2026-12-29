import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../core/config/dev_accounts.dart';
import '../../core/network/api_client.dart' show ApiException, LimitReached;
import '../../core/storage/tab_storage.dart';
import '../models/models.dart';
import 'admin_data_source.dart';
import 'key_value_store.dart';

export '../../core/network/api_client.dart' show LimitReached;

/// DEMO accounts, usage and audit log kept on this device (browser storage on
/// the web). Good for showing the flow; NOT security — anyone with the device
/// can read the storage. Real accounts live in the backend (server mode).
///
/// Messages and rules match backend/app/services/auth.py and limits.py.
class LocalAdminStore implements AdminDataSource {
  LocalAdminStore(this._kv, {DevAccounts? seed, DateTime Function()? now, TabStorage? tab})
      : _tab = tab,
        _seed = seed ?? DevAccounts.fromEnvironment(),
        _now = now ?? DateTime.now;

  final KeyValueStore _kv;

  /// Who is signed in is kept here, so closing the tab signs out as it does
  /// with the server. Without one it is kept with everything else.
  final TabStorage? _tab;
  final DevAccounts _seed;
  final DateTime Function() _now;
  final _random = Random.secure();
  bool _seeded = false;

  static const kUsers = 'nj.accounts', kSession = 'nj.session', kSessionEnds = 'nj.session_ends', kUsage = 'nj.usage', kAudit = 'nj.audit';
  static const kTopups = 'nj.topups', kLogins = 'nj.logins', kSettings = 'nj.settings';
  static const kChats = 'nj.chats', kProjects = 'nj.projects';
  static const kStyles = 'nj.styles', kShares = 'nj.shares', kComments = 'nj.comments';

  static const wrong = 'Wrong email or password.';
  static const locked = 'Account locked. Try again in 15 minutes.';
  static const notAdmin = "This account isn't an admin.";
  static const lastSuper = 'There must be at least one active super admin.';
  static const passwordRule = 'Use at least 10 characters with a letter, a number and a symbol.';
  static const _statusMessages = {
    'pending': 'Your account is waiting for admin approval.',
    'disabled': 'This account is disabled. Ask an admin.',
    'rejected': 'Your request for access was not approved.',
  };

  @override
  bool get isLocal => true;

  // ------------------------------------------------------------ storage

  Future<List<Map<String, dynamic>>> _list(String key) async {
    final s = await _kv.getString(key);
    if (s == null) return [];
    try {
      return [for (final e in jsonDecode(s) as List) Map<String, dynamic>.from(e as Map)];
    } on FormatException {
      return [];
    }
  }

  Future<void> _save(String key, List<Map<String, dynamic>> list, {int keep = 5000}) =>
      _kv.setString(key, jsonEncode(list.length > keep ? list.sublist(list.length - keep) : list));

  Future<List<Map<String, dynamic>>> _users() async {
    await ensureSeeded();
    return _list(kUsers);
  }

  String _iso(DateTime t) => t.toUtc().toIso8601String();
  DateTime? _at(Object? v) => v is String ? DateTime.tryParse(v) : null;
  // 1 << 30, not 1 << 32: on the web shifts are 32-bit, so 1 << 32 is 0 and nextInt(0) throws.
  String _id() => '${_now().microsecondsSinceEpoch.toRadixString(36)}${_random.nextInt(1 << 30).toRadixString(36)}';

  // ------------------------------------------------------------ passwords

  String _hash(String password, String salt) => sha256.convert(utf8.encode('$salt:$password')).toString();

  Map<String, String> _newHash(String password) {
    final salt = base64Url.encode(List<int>.generate(16, (_) => _random.nextInt(256)));
    return {'salt': salt, 'hash': _hash(password, salt)};
  }

  static String? checkPasswordRule(String p) =>
      p.length < 10 || !RegExp('[A-Za-z]').hasMatch(p) || !RegExp(r'\d').hasMatch(p) || !RegExp('[^A-Za-z0-9]').hasMatch(p) ? passwordRule : null;

  static String normalizeEmail(String e) => e.trim().toLowerCase();

  /// Creates the default accounts the first time (only those with a password).
  Future<void> ensureSeeded() async {
    if (_seeded) return;
    _seeded = true;
    final users = await _list(kUsers);
    var changed = false;
    for (final (email, password, role, name) in [
      (_seed.adminEmail, _seed.adminPassword, Role.superAdmin, 'John Deo'),
      (_seed.userEmail, _seed.userPassword, Role.user, 'Cat Deo'),
    ]) {
      final e = normalizeEmail(email);
      if (password.isEmpty || e.isEmpty || users.any((u) => u['email'] == e)) continue;
      users.add({
        'id': _id(),
        'email': e,
        'name': name,
        'department': '',
        'role': role.json,
        'status': 'active',
        'must_change_password': true,
        'failed': 0,
        'created_at': _iso(_now()),
        ..._newHash(password),
      });
      changed = true;
    }
    if (changed) await _save(kUsers, users);
  }

  String _tempPassword() => 'Nj-${base64Url.encode(List<int>.generate(6, (_) => _random.nextInt(256)))}-${10 + _random.nextInt(90)}';

  /// Adds an account, or says what is wrong with it. The server has the same rules.
  Future<Map<String, dynamic>> _newAccount({required String name, required String email, required String password, required Map<String, dynamic> fields, List<String> domains = const []}) async {
    final users = await _users();
    final e = normalizeEmail(email);
    final domain = e.split('@').last;
    final problem = name.trim().isEmpty
        ? 'Enter a name.'
        : !e.contains('@') || !domain.contains('.')
            ? 'Enter a valid email address.'
            : domains.isNotEmpty && !domains.contains(domain)
                ? 'Use your work email (${domains.join(', ')}).'
                : checkPasswordRule(password);
    if (problem != null) throw ApiException(problem, statusCode: 422);
    if (users.any((u) => u['email'] == e)) throw const ApiException('An account with this email already exists.', statusCode: 409);
    final u = {'id': _id(), 'email': e, 'name': name.trim(), 'failed': 0, 'created_at': _iso(_now()), ...fields, ..._newHash(password)};
    await _save(kUsers, [...users, u]);
    return u;
  }

  Future<void> signUp({required String name, required String email, required String password, String department = '', String reason = ''}) async {
    final s = await settings();
    if (!s.signupOpen) throw const ApiException('Sign-up is closed. Ask an admin for an account.', statusCode: 403);
    await _newAccount(
      name: name,
      email: email,
      password: password,
      domains: s.allowedDomains,
      fields: {'role': Role.user.json, 'status': 'pending', 'department': department.trim(), 'reason': reason.trim(), 'must_change_password': false},
    );
  }

  UserProfile _profile(Map<String, dynamic> u) => UserProfile.fromJson(u);

  // ------------------------------------------------------------ session

  Future<UserProfile?> currentUser() async {
    final id = await _session(kSession);
    if (id == null) return null;
    if (!((await sessionEnds())?.isAfter(_now()) ?? false)) {
      await signOut();
      return null;
    }
    final u = (await _users()).where((u) => u['id'] == id).firstOrNull;
    if (u == null || u['status'] != 'active') {
      await _setSession(kSession, null);
      return null;
    }
    return _profile(u);
  }

  Future<UserProfile> signIn({required String email, required String password, required bool asAdmin}) async {
    final users = await _users();
    final e = normalizeEmail(email);
    final i = users.indexWhere((u) => u['email'] == e);
    final now = _now();

    Future<Never> fail(String reason, String message) async {
      await _log(kLogins, {'user_id': i < 0 ? null : users[i]['id'], 'email': e, 'success': false, 'reason': reason});
      await _save(kUsers, users);
      throw ApiException(message, statusCode: message == wrong ? 401 : 403);
    }

    if (i < 0) await fail('unknown email', wrong);
    final u = users[i];
    final lockedUntil = _at(u['locked_until']);
    if (lockedUntil != null && lockedUntil.isAfter(now)) await fail('locked', locked);
    if (_hash(password, u['salt'] as String) != u['hash']) {
      u['failed'] = (u['failed'] as int? ?? 0) + 1;
      if ((u['failed'] as int) >= 5) {
        u['failed'] = 0;
        u['locked_until'] = _iso(now.add(const Duration(minutes: 15)));
      }
      await fail('wrong password', wrong);
    }
    u['failed'] = 0;
    u.remove('locked_until');
    final statusMessage = _statusMessages[u['status']];
    if (statusMessage != null) await fail('status ${u['status']}', statusMessage);
    if (asAdmin && !Role.parse(u['role']).isAdmin) await fail('not admin', notAdmin);

    u['last_login_at'] = u['last_active_at'] = _iso(now);
    await _save(kUsers, users);
    await _log(kLogins, {'user_id': u['id'], 'email': e, 'success': true, 'reason': asAdmin ? 'admin' : 'user'});
    await _setSession(kSession, u['id'] as String);
    await _startHour();
    return _profile(u);
  }

  Future<void> signOut() async {
    await _setSession(kSession, null);
    await _setSession(kSessionEnds, null);
  }

  Future<String?> _session(String key) async => _tab == null ? _kv.getString(key) : _tab.read(key);

  Future<void> _setSession(String key, String? value) async {
    if (_tab != null) return _tab.write(key, value);
    value == null ? await _kv.remove(key) : await _kv.setString(key, value);
  }

  /// A sign-in lasts one hour, as on the server.
  Future<void> _startHour() => _setSession(kSessionEnds, '${_now().add(const Duration(hours: 1)).millisecondsSinceEpoch}');

  Future<DateTime?> sessionEnds() async {
    final ms = int.tryParse(await _session(kSessionEnds) ?? '');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> changePassword(String current, String next) async {
    final me = await _me();
    final users = await _users();
    final u = users.firstWhere((u) => u['id'] == me.id);
    if (_hash(current, u['salt'] as String) != u['hash']) throw const ApiException('Your current password is wrong.', statusCode: 422);
    final rule = checkPasswordRule(next);
    if (rule != null) throw ApiException(rule, statusCode: 422);
    u.addAll(_newHash(next));
    u['must_change_password'] = false;
    await _save(kUsers, users);
    await _startHour();
  }

  Future<UserProfile> _me() async => await currentUser() ?? (throw const ApiException('Please sign in.', statusCode: 401));

  // ----------------------------------------------- for the collaboration store

  /// Anyone with an account (any status), or null.
  Future<UserProfile?> userById(String id) async {
    final u = (await _users()).where((u) => u['id'] == id).firstOrNull;
    return u == null ? null : _profile(u);
  }

  /// An active account with this email, or null (pending, disabled… don't count).
  Future<UserProfile?> activeUserByEmail(String email) async {
    final e = normalizeEmail(email);
    final u = (await _users()).where((u) => u['email'] == e && u['status'] == 'active').firstOrNull;
    return u == null ? null : _profile(u);
  }

  /// Adds a line to the audit log, as an admin action does.
  Future<void> logAudit(UserProfile actor, String action, String target, [String detail = '']) =>
      _log(kAudit, {'actor': actor.email, 'action': action, 'target': target, 'detail': detail});

  Future<UserProfile> _admin() async {
    final me = await _me();
    if (!me.isAdmin) throw const ApiException('Only admins can do this.', statusCode: 403);
    return me;
  }

  // ---------------------------------------------------------------- logs

  Future<void> _log(String key, Map<String, dynamic> row) async =>
      _save(key, [...await _list(key), {...row, 'at': _iso(_now())}], keep: key == kUsage ? 20000 : 2000);

  Future<void> _audit(UserProfile actor, String action, Map<String, dynamic> target, [String detail = '']) =>
      _log(kAudit, {'actor': actor.email, 'action': action, 'target': target['email'] ?? '', 'detail': detail});

  // --------------------------------------------------------------- usage

  /// India has no daylight saving: IST is always UTC+5:30.
  static const _ist = Duration(hours: 5, minutes: 30);

  ({DateTime day, DateTime month}) _starts(DateTime now) {
    final local = now.toUtc().add(_ist);
    final day = DateTime.utc(local.year, local.month, local.day).subtract(_ist);
    final month = DateTime.utc(local.year, local.month).subtract(_ist);
    return (day: day, month: month);
  }

  String _monthKey(DateTime now) {
    final l = now.toUtc().add(_ist);
    return '${l.year}-${l.month.toString().padLeft(2, '0')}';
  }

  Future<UsageSummary> usage(String userId) async {
    final settings = await this.settings();
    final u = (await _users()).firstWhere((u) => u['id'] == userId, orElse: () => {});
    final now = _now();
    final s = _starts(now);
    final reset = _at(u['day_reset_at']);
    final resetToday = reset != null && !reset.isBefore(s.day);
    var month = 0, day = 0;
    for (final e in await _list(kUsage)) {
      if (e['user'] != userId || e['success'] != true || !(e['kind'] == 'generate' || e['kind'] == 'srs')) continue;
      final at = _at(e['at'])!;
      if (!at.isBefore(s.month)) month++;
      // After "reset today", only what happens after the reset counts.
      if (resetToday ? at.isAfter(reset) : !at.isBefore(s.day)) day++;
    }
    final topUp = (await _list(kTopups)).where((t) => t['user'] == userId && t['month'] == _monthKey(now)).fold<int>(0, (a, t) => a + (t['extra'] as int));
    return UsageSummary(
      monthUsed: month,
      monthLimit: (u['monthly'] as int? ?? settings.monthly) + topUp,
      dayUsed: day,
      dayLimit: u['daily'] as int? ?? settings.daily,
    );
  }

  Future<UsageSummary> checkLimit(String userId) async {
    final s = await usage(userId);
    final msg = s.blockedMessage;
    if (msg != null) throw LimitReached(msg);
    return s;
  }

  Future<void> recordUsage(String userId, {required String kind, required String model, required bool success, String error = '', double seconds = 0, String? chatId}) =>
      _log(kUsage, {'user': userId, 'kind': kind, 'model': model, 'success': success, 'error': error, 'seconds': seconds, 'chat': chatId});

  // --------------------------------------------------------- admin: users

  Future<AdminUser> _row(Map<String, dynamic> u) async => AdminUser(
        profile: _profile(u),
        usage: await usage(u['id'] as String),
        lastActive: _at(u['last_active_at'])?.toLocal(),
        lastLogin: _at(u['last_login_at'])?.toLocal(),
        created: _at(u['created_at'])?.toLocal(),
        reason: u['reason'] as String? ?? '',
      );

  @override
  Future<List<AdminUser>> users({AccountStatus? status, String query = ''}) async {
    await _admin();
    final q = query.trim().toLowerCase();
    final rows = [
      for (final u in await _users())
        if ((status == null || u['status'] == status.name) &&
            (q.isEmpty || (u['email'] as String).contains(q) || (u['name'] as String).toLowerCase().contains(q)))
          await _row(u),
    ];
    rows.sort((a, b) => (a.profile.status == AccountStatus.pending ? 0 : 1).compareTo(b.profile.status == AccountStatus.pending ? 0 : 1));
    return rows;
  }

  Future<(List<Map<String, dynamic>>, Map<String, dynamic>)> _target(String id) async {
    final users = await _users();
    final u = users.where((u) => u['id'] == id).firstOrNull;
    if (u == null) throw const ApiException("That user wasn't found.", statusCode: 404);
    return (users, u);
  }

  void _guard(UserProfile actor, Map<String, dynamic> target) {
    if (Role.parse(target['role']).isAdmin && !actor.isSuperAdmin) {
      throw const ApiException('Only a super admin can change another admin.', statusCode: 403);
    }
  }

  void _keepSuper(List<Map<String, dynamic>> users, Map<String, dynamic> target) {
    if (target['role'] != Role.superAdmin.json || target['status'] != 'active') return;
    final others = users.where((u) => u['id'] != target['id'] && u['role'] == Role.superAdmin.json && u['status'] == 'active');
    if (others.isEmpty) throw const ApiException(lastSuper, statusCode: 422);
  }

  @override
  Future<AdminUserDetail> user(String id) async {
    await _admin();
    final (_, u) = await _target(id);
    final topUp = (await _list(kTopups)).where((t) => t['user'] == id && t['month'] == _monthKey(_now())).fold<int>(0, (a, t) => a + (t['extra'] as int));
    return AdminUserDetail(user: await _row(u), limit: UserLimit(monthly: u['monthly'] as int?, daily: u['daily'] as int?, topUp: topUp));
  }

  @override
  Future<String?> addUser({required String name, required String email, String department = '', Role role = Role.user, String password = ''}) async {
    final me = await _admin();
    if (role.isAdmin && !me.isSuperAdmin) throw const ApiException('Only a super admin can add an admin.', statusCode: 403);
    final made = password.isEmpty ? _tempPassword() : null;
    final u = await _newAccount(
      name: name,
      email: email,
      password: made ?? password,
      fields: {'role': role.json, 'status': 'active', 'department': department.trim(), 'must_change_password': true},
    );
    await _audit(me, 'user.create', u, 'role ${role.json}');
    return made;
  }

  @override
  Future<AdminUser> approve(String id) => setStatus(id, AccountStatus.active);

  @override
  Future<AdminUser> reject(String id) => setStatus(id, AccountStatus.rejected);

  @override
  Future<AdminUser> setEnabled(String id, bool enabled) => setStatus(id, enabled ? AccountStatus.active : AccountStatus.disabled);

  Future<AdminUser> setStatus(String id, AccountStatus status) async {
    final me = await _admin();
    final (users, u) = await _target(id);
    _guard(me, u);
    if (status != AccountStatus.active) _keepSuper(users, u);
    final before = u['status'] as String;
    u['status'] = status.name;
    await _save(kUsers, users);
    final action = switch ((before, status)) {
      ('pending', AccountStatus.active) => 'user.approve',
      (_, AccountStatus.rejected) => 'user.reject',
      (_, AccountStatus.active) => 'user.enable',
      _ => 'user.disable',
    };
    await _audit(me, action, u, '$before → ${status.name}');
    if (status != AccountStatus.active && await _session(kSession) == id) await signOut();
    return _row(u);
  }

  @override
  Future<AdminUser> updateUser(String id, {Role? role, String? name, String? department}) async {
    final me = await _admin();
    final (users, u) = await _target(id);
    _guard(me, u);
    final changes = <String>[];
    if (role != null && role.json != u['role']) {
      if (!me.isSuperAdmin) throw const ApiException('Only a super admin can change roles.', statusCode: 403);
      if (role != Role.superAdmin) _keepSuper(users, u);
      changes.add('role ${u['role']} → ${role.json}');
      u['role'] = role.json;
    }
    if (name != null && name.trim().isNotEmpty) u['name'] = name.trim();
    if (department != null) u['department'] = department.trim();
    await _save(kUsers, users);
    await _audit(me, 'user.update', u, changes.join(', '));
    return _row(u);
  }

  @override
  Future<String> resetPassword(String id) async {
    final me = await _admin();
    final (users, u) = await _target(id);
    _guard(me, u);
    final temp = _tempPassword();
    u.addAll(_newHash(temp));
    u['must_change_password'] = true;
    u['failed'] = 0;
    u.remove('locked_until');
    await _save(kUsers, users);
    await _audit(me, 'user.reset_password', u);
    return temp;
  }

  @override
  Future<void> setLimit(String id, {int? monthly, int? daily}) async {
    final me = await _admin();
    final (users, u) = await _target(id);
    monthly == null ? u.remove('monthly') : u['monthly'] = monthly;
    daily == null ? u.remove('daily') : u['daily'] = daily;
    await _save(kUsers, users);
    await _audit(me, 'limits.set', u, 'month ${monthly ?? 'default'} · day ${daily ?? 'default'}');
  }

  @override
  Future<void> addTopUp(String id, int extra, {String reason = ''}) async {
    final me = await _admin();
    final (_, u) = await _target(id);
    await _log(kTopups, {'user': id, 'month': _monthKey(_now()), 'extra': extra, 'reason': reason});
    await _audit(me, 'limits.topup', u, '+$extra${reason.isEmpty ? '' : ' · $reason'}');
  }

  @override
  Future<void> resetToday(String id) async {
    final me = await _admin();
    final (users, u) = await _target(id);
    u['day_reset_at'] = _iso(_now());
    await _save(kUsers, users);
    await _audit(me, 'limits.reset_today', u);
  }

  // ------------------------------------------------------ admin: history

  Future<List<Map<String, dynamic>>> _chats() => _list(kChats);

  @override
  Future<List<Chat>> userChats(String id) async {
    final me = await _admin();
    final (_, u) = await _target(id);
    await _audit(me, 'user.view_history', u, 'chats');
    return [for (final j in await _chats()) if (j['owner_id'] == id) Chat.fromJson(j)];
  }

  @override
  Future<List<LoginRecord>> userLogins(String id) async {
    await _admin();
    return [
      for (final e in (await _list(kLogins)).reversed)
        if (e['user_id'] == id) LoginRecord(time: _at(e['at'])!.toLocal(), success: e['success'] == true, reason: e['reason'] as String? ?? ''),
    ];
  }

  @override
  Future<List<PromptRow>> prompts({String query = '', String? userId}) async {
    final me = await _admin();
    final people = {for (final u in await _users()) u['id']: u};
    final q = query.trim().toLowerCase();
    final rows = <PromptRow>[];
    for (final j in await _chats()) {
      final owner = people[j['owner_id']];
      if (userId != null && j['owner_id'] != userId) continue;
      final chat = Chat.fromJson(j);
      for (final m in chat.messages) {
        if (m.sender != Sender.user || (q.isNotEmpty && !m.text.toLowerCase().contains(q))) continue;
        rows.add(PromptRow(
          text: m.text,
          time: chat.updated,
          chatId: chat.id,
          chatTitle: chat.title,
          userId: owner?['id'] as String? ?? '',
          userName: owner?['name'] as String? ?? '—',
          userEmail: owner?['email'] as String? ?? '—',
        ));
      }
    }
    await _log(kAudit, {'actor': me.email, 'action': 'prompts.view', 'target': '', 'detail': query});
    rows.sort((a, b) => b.time.compareTo(a.time));
    return rows;
  }

  @override
  Future<List<AdminProject>> projects() async {
    await _admin();
    final people = {for (final u in await _users()) u['id']: u['email']};
    return [for (final j in await _list(kProjects)) AdminProject(project: ReferenceProject.fromJson(j), ownerEmail: people[j['owner_id']] as String? ?? '—')];
  }

  @override
  Future<List<AdminDesign>> designs() async {
    final me = await _admin();
    final people = {for (final u in await _users()) u['id']: u['email']};
    final out = [
      for (final j in await _chats())
        if (Chat.fromJson(j) case final c when c.current != null)
          AdminDesign(chatId: c.id, chatTitle: c.title, userEmail: people[j['owner_id']] as String? ?? '—', label: c.current!.id, html: c.current!.html, time: c.current!.time, model: c.current!.model),
    ];
    await _log(kAudit, {'actor': me.email, 'action': 'designs.view', 'target': '', 'detail': ''});
    return out..sort((a, b) => b.time.compareTo(a.time));
  }

  @override
  Future<List<AuditEntry>> audit({String? action}) async {
    await _admin();
    return [
      for (final e in (await _list(kAudit)).reversed)
        if (action == null || e['action'] == action)
          AuditEntry(action: e['action'] as String, actor: e['actor'] as String? ?? '', target: e['target'] as String? ?? '', time: _at(e['at'])!.toLocal(), detail: e['detail'] as String? ?? ''),
    ];
  }

  // Errors are only collected by the backend; the screen says so in demo mode.

  @override
  Future<List<AppError>> errors({required bool fixed}) async => const [];

  @override
  Future<void> setErrorFixed(String id, bool fixed) async {}

  @override
  Future<String> errorReport() async => '';

  // ----------------------------------------------------- admin: overview

  @override
  Future<AdminOverview> overview({int days = 30}) async {
    await _admin();
    final now = _now();
    final s = _starts(now);
    final rangeStart = s.day.subtract(Duration(days: days - 1));
    final users = await _users();
    final events = [for (final e in await _list(kUsage)) if ((e['kind'] == 'generate' || e['kind'] == 'srs') && !_at(e['at'])!.isBefore(rangeStart)) e];
    final ok = events.where((e) => e['success'] == true).toList();
    int dayIndex(DateTime t) => t.difference(rangeStart).inDays;
    final perDay = List<int>.filled(days, 0);
    for (final e in ok) {
      final i = dayIndex(_at(e['at'])!);
      if (i >= 0 && i < days) perDay[i]++;
    }
    final month = [for (final e in await _list(kUsage)) if (e['success'] == true && (e['kind'] == 'generate' || e['kind'] == 'srs') && !_at(e['at'])!.isBefore(s.month)) e];
    final byUser = <String, int>{};
    for (final e in month) {
      byUser[e['user'] as String] = (byUser[e['user']] ?? 0) + 1;
    }
    final emails = {for (final u in users) u['id']: u};
    final byModel = <String, List<Map<String, dynamic>>>{};
    for (final e in events) {
      byModel.putIfAbsent(e['model'] as String? ?? '—', () => []).add(e);
    }
    bool activeSince(Map<String, dynamic> u, DateTime t) => _at(u['last_active_at'])?.isBefore(t) == false;
    final top = byUser.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return AdminOverview(
      activeToday: users.where((u) => activeSince(u, s.day)).length,
      activeMonth: users.where((u) => activeSince(u, s.month)).length,
      gensToday: perDay.last,
      gensMonth: month.length,
      successRate: events.isEmpty ? null : ok.length / events.length,
      avgSeconds: ok.isEmpty ? null : ok.fold<double>(0, (a, e) => a + ((e['seconds'] as num?)?.toDouble() ?? 0)) / ok.length,
      pending: users.where((u) => u['status'] == 'pending').length,
      usersTotal: users.length,
      daily: [for (var i = 0; i < days; i++) DayCount(rangeStart.add(_ist).add(Duration(days: i)), perDay[i])],
      topUsers: [for (final e in top.take(5)) NamedCount(emails[e.key]?['name'] as String? ?? '—', e.value, detail: emails[e.key]?['email'] as String? ?? '')],
      topModels: [
        for (final m in byModel.entries)
          NamedCount(m.key, m.value.where((e) => e['success'] == true).length, detail: '${m.value.where((e) => e['success'] != true).length} failed'),
      ],
      recentFailures: [
        for (final e in events.where((e) => e['success'] != true).toList().reversed.take(10))
          NamedCount(emails[e['user']]?['email'] as String? ?? '—', 0, detail: e['error'] as String? ?? ''),
      ],
    );
  }

  // ------------------------------------------------------------ settings

  @override
  Future<AppSettingsData> settings() async {
    final s = await _kv.getString(kSettings);
    return s == null ? const AppSettingsData() : AppSettingsData.fromJson(jsonDecode(s) as Map<String, dynamic>);
  }

  @override
  Future<AppSettingsData> saveSettings(AppSettingsData s) async {
    final me = await _admin();
    final before = await settings();
    final signupChanged = s.signupOpen != before.signupOpen || s.allowedDomains.join(',') != before.allowedDomains.join(',') || s.retentionDays != before.retentionDays;
    if (signupChanged && !me.isSuperAdmin) throw const ApiException('Only a super admin can do this.', statusCode: 403);
    await _kv.setString(kSettings, jsonEncode(s.toJson()));
    await _log(kAudit, {'actor': me.email, 'action': 'settings.update', 'target': 'Settings', 'detail': 'month ${s.monthly} · day ${s.daily} · ${s.maxUploadMb} MB'});
    return s;
  }
}
