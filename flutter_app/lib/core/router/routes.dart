/// All paths in one place, so screens never type a URL by hand.
class Routes {
  static const login = '/login';
  static const signUp = '/signup';
  static const newChat = '/new';
  static const screenshot = '/new/screenshot';
  static const srs = '/new/srs';
  static const projects = '/projects';
  static const prototypes = '/prototypes';
  static const history = '/history';
  static const styles = '/styles';
  static const shared = '/shared';
  static const settings = '/settings';
  static const aiModels = '/settings/ai-model';
  static const aiModelHelp = '/settings/ai-model/help';
  static const changePassword = '/account/password';

  // Admin panel (admins only; the router sends everyone else to /new).
  static const admin = '/admin';
  static const adminUsers = '/admin/users';
  static const adminPrompts = '/admin/prompts';
  static const adminProjects = '/admin/projects';
  static const adminDesigns = '/admin/designs';
  static const adminLimits = '/admin/limits';
  static const adminAudit = '/admin/audit';
  static const adminErrors = '/admin/errors';
  static const adminSettings = '/admin/settings';
  static String adminUser(String id) => '/admin/users/$id';

  static String chat(String id) => '/chat/$id';
  static String sharedChat(String id) => '/shared/$id';
  static String versions(String chatId) => '/chat/$chatId/versions';
  static String preview(String chatId) => '/chat/$chatId/preview';

  // With a chat: choosing a project there sets it on that chat and goes back.
  static String projectsFor(String? chatId) => '$projects${_for(chatId)}';
  static String analysis(String projectId, {String? chatId}) => '$projects/$projectId${_for(chatId)}';
  static String _for(String? chatId) => chatId == null ? '' : '?chat=${Uri.encodeQueryComponent(chatId)}';

  /// The chat that a path like /chat/c1 or /chat/c1/versions belongs to.
  static String? chatIn(String path) => path.startsWith('/chat/') ? path.split('/')[2] : null;

  static String aiModelEdit(String id) => '/settings/ai-model/$id'; // id or 'new'
}
