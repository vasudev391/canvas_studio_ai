import '../models/models.dart';

/// What the admin panel reads and changes. Two implementations:
///  * [LocalAdminStore] — demo: accounts and usage on this device only.
///  * [HttpAdminDataSource] — the backend's /api/admin routes.
/// The signed-in admin is the one acting; the server checks the role.
abstract interface class AdminDataSource {
  bool get isLocal;

  Future<AdminOverview> overview({int days = 30});

  Future<List<AdminUser>> users({AccountStatus? status, String query = ''});
  Future<AdminUserDetail> user(String id);

  /// Adds a person who can sign in at once. Without a [password] one is made
  /// and returned, to give to the person.
  Future<String?> addUser({required String name, required String email, String department = '', Role role = Role.user, String password = ''});
  Future<AdminUser> approve(String id); // pending → active, emails the person
  Future<AdminUser> reject(String id);
  Future<AdminUser> setEnabled(String id, bool enabled); // disabling ends their sessions
  Future<AdminUser> updateUser(String id, {Role? role, String? name, String? department});

  /// Returns a one-time password to give the person.
  Future<String> resetPassword(String id);

  Future<void> setLimit(String id, {int? monthly, int? daily});
  Future<void> addTopUp(String id, int extra, {String reason = ''});
  Future<void> resetToday(String id);

  Future<List<Chat>> userChats(String id);
  Future<List<LoginRecord>> userLogins(String id);

  Future<List<PromptRow>> prompts({String query = '', String? userId});
  Future<List<AdminProject>> projects();
  Future<List<AdminDesign>> designs();
  Future<List<AuditEntry>> audit({String? action});

  Future<List<AppError>> errors({required bool fixed});
  Future<void> setErrorFixed(String id, bool fixed);
  Future<String> errorReport(); // all open errors as text

  Future<AppSettingsData> settings();
  Future<AppSettingsData> saveSettings(AppSettingsData s);
}
