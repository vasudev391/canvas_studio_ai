import '../models/models.dart';

/// Where the data comes from. Two implementations:
///  * [MockStudioDataSource] — in memory, for the demo and tests.
///  * [HttpStudioDataSource] — the FastAPI backend over REST.
/// Chosen in core/di/providers.dart from AppConfig.useMock.
abstract interface class StudioDataSource {
  // Auth
  Future<(UserProfile, String token)> signIn();
  Future<void> signOut();

  // Projects
  Future<List<ReferenceProject>> projects();
  Stream<double> importProject(String path); // analysis progress 0..1
  Future<ReferenceProject> project(String id);
  Future<DesignProfile> designProfile(String projectId);
  Future<void> setWidgetReuse(String projectId, String widget, bool reuse);

  // Chats
  Future<List<Chat>> chats();
  Future<Chat> createChat({required String title, required String projectId, required InputKind input});
  Future<void> updateChat(String id, {String? title, bool? archived});
  Future<void> deleteChat(String id);

  /// Streams progress steps, then a final event with the new revision.
  Stream<GenerationEvent> generate({required String chatId, required String prompt, String? selectedComponent, SummaryLayout? currentLayout, String? providerId});
  Future<Revision> restoreRevision(String chatId, String revisionId);

  // Inputs
  Future<ScreenshotAnalysis> analyseScreenshot({required String projectId, required List<int> bytes, required String fileName});
  Future<SrsAnalysis> analyseSrs({required String projectId, required List<int> bytes, required String fileName});

  // Prototypes
  Future<List<Prototype>> prototypes();
  Future<Prototype> setAccess(String prototypeId, Access access, {List<String>? people});

  // AI model providers (stored by the backend; the API key never comes back)
  Future<LlmSettings> llmSettings();
  Future<LlmProvider> saveLlmProvider(LlmProvider p);
  Future<void> deleteLlmProvider(String id);
  Future<void> setActiveLlm(String id);
  Future<LlmTestResult> testLlm(LlmProvider p);
}
