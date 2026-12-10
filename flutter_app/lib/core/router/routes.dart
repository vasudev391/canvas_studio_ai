/// All paths in one place, so screens never type a URL by hand.
class Routes {
  static const login = '/login';
  static const newChat = '/new';
  static const screenshot = '/new/screenshot';
  static const srs = '/new/srs';
  static const projects = '/projects';
  static const prototypes = '/prototypes';
  static const history = '/history';
  static const settings = '/settings';
  static const aiModels = '/settings/ai-model';

  static String chat(String id) => '/chat/$id';
  static String versions(String chatId) => '/chat/$chatId/versions';
  static String preview(String chatId) => '/chat/$chatId/preview';
  static String analysis(String projectId) => '/projects/$projectId';
  static String aiModelEdit(String id) => '/settings/ai-model/$id'; // id or 'new'
}
