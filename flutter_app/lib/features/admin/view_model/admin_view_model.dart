import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/monitoring/error_reporter.dart';
import '../../../data/models/models.dart';
import '../../../data/sources/admin_data_source.dart';

/// Admin panel ViewModels. Reads are FutureProviders (one per screen); every
/// change goes through [AdminActions], which refreshes what it touched.

AdminDataSource _src(Ref ref) => ref.watch(adminDataSourceProvider);

final adminIsDemoProvider = Provider<bool>((ref) => ref.watch(adminDataSourceProvider).isLocal);

/// Overview period in days (7 / 30 / 90).
class OverviewDays extends Notifier<int> {
  @override
  int build() => 30;
  void set(int days) => state = days;
}

final overviewDaysProvider = NotifierProvider<OverviewDays, int>(OverviewDays.new);

final adminOverviewProvider = FutureProvider.autoDispose<AdminOverview>((ref) => _src(ref).overview(days: ref.watch(overviewDaysProvider)));

/// Users screen: which status tab and the search text.
class UsersFilter {
  const UsersFilter({this.status, this.query = ''});
  final AccountStatus? status; // null = all
  final String query;
}

class UsersFilterNotifier extends Notifier<UsersFilter> {
  @override
  UsersFilter build() => const UsersFilter();
  void status(AccountStatus? s) => state = UsersFilter(status: s, query: state.query);
  void query(String q) => state = UsersFilter(status: state.status, query: q);
}

final usersFilterProvider = NotifierProvider<UsersFilterNotifier, UsersFilter>(UsersFilterNotifier.new);

/// Everyone matching the search; the screen filters by status so the tab
/// counts stay right.
final adminUsersProvider = FutureProvider.autoDispose<List<AdminUser>>((ref) => _src(ref).users(query: ref.watch(usersFilterProvider.select((f) => f.query))));

/// Everyone, whatever is typed in the Users search.
final adminEveryoneProvider = FutureProvider.autoDispose<List<AdminUser>>((ref) => _src(ref).users());

final adminUserProvider = FutureProvider.autoDispose.family<AdminUserDetail, String>((ref, id) => _src(ref).user(id));
final adminUserChatsProvider = FutureProvider.autoDispose.family<List<Chat>, String>((ref, id) => _src(ref).userChats(id));
final adminUserLoginsProvider = FutureProvider.autoDispose.family<List<LoginRecord>, String>((ref, id) => _src(ref).userLogins(id));

final adminPromptsProvider = FutureProvider.autoDispose.family<List<PromptRow>, String>((ref, query) => _src(ref).prompts(query: query));
final adminProjectsProvider = FutureProvider.autoDispose<List<AdminProject>>((ref) => _src(ref).projects());
final adminDesignsProvider = FutureProvider.autoDispose<List<AdminDesign>>((ref) => _src(ref).designs());
final adminAuditProvider = FutureProvider.autoDispose<List<AuditEntry>>((ref) => _src(ref).audit());
final adminErrorsProvider = FutureProvider.autoDispose.family<List<AppError>, bool>((ref, fixed) => _src(ref).errors(fixed: fixed));
final adminSettingsProvider = FutureProvider.autoDispose<AppSettingsData>((ref) => _src(ref).settings());

/// Pending count for the badge on "Users".
final pendingCountProvider = FutureProvider.autoDispose<int>((ref) async => (await _src(ref).users(status: AccountStatus.pending)).length);

/// Every admin change. Each returns an error message, or null when it worked.
class AdminActions {
  AdminActions(this._ref);
  final Ref _ref;

  AdminDataSource get _s => _ref.read(adminDataSourceProvider);

  Future<String?> _run(Future<void> Function() action, {String? userId}) async {
    try {
      await action();
      _ref
        ..invalidate(adminUsersProvider)
        ..invalidate(adminEveryoneProvider)
        ..invalidate(pendingCountProvider)
        ..invalidate(adminOverviewProvider)
        ..invalidate(adminAuditProvider)
        ..invalidate(adminErrorsProvider)
        ..invalidate(adminSettingsProvider);
      if (userId != null) _ref.invalidate(adminUserProvider(userId));
      return null;
    } catch (e, st) {
      reportError(e, st);
      return e.toString().replaceFirst(RegExp(r' \(\d{3}\)$'), '');
    }
  }

  Future<String?> approve(String id) => _run(() => _s.approve(id), userId: id);
  Future<String?> reject(String id) => _run(() => _s.reject(id), userId: id);
  Future<String?> setEnabled(String id, bool enabled) => _run(() => _s.setEnabled(id, enabled), userId: id);
  Future<String?> setRole(String id, Role role) => _run(() => _s.updateUser(id, role: role), userId: id);
  Future<String?> setLimit(String id, {int? monthly, int? daily}) => _run(() => _s.setLimit(id, monthly: monthly, daily: daily), userId: id);
  Future<String?> topUp(String id, int extra, {String reason = ''}) => _run(() => _s.addTopUp(id, extra, reason: reason), userId: id);
  Future<String?> resetToday(String id) => _run(() => _s.resetToday(id), userId: id);
  Future<String?> saveSettings(AppSettingsData s) => _run(() => _s.saveSettings(s));

  Future<String?> setErrorFixed(String id, bool fixed) => _run(() => _s.setErrorFixed(id, fixed));

  /// Returns (all open errors as text, error).
  Future<(String?, String?)> errorReport() async {
    String? text;
    final err = await _run(() async => text = await _s.errorReport());
    return (text, err);
  }

  /// Returns (the password made for them, error). No password when one was typed.
  Future<(String?, String?)> addUser({required String name, required String email, String department = '', Role role = Role.user, String password = ''}) async {
    String? made;
    final err = await _run(() async => made = await _s.addUser(name: name, email: email, department: department, role: role, password: password));
    return (made, err);
  }

  /// Returns (temporary password, error).
  Future<(String?, String?)> resetPassword(String id) async {
    String? temp;
    final err = await _run(() async => temp = await _s.resetPassword(id), userId: id);
    return (temp, err);
  }
}

final adminActionsProvider = Provider<AdminActions>(AdminActions.new);
