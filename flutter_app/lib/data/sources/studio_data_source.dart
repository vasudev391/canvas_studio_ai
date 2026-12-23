import '../models/models.dart';

/// Where data lives and who talks to the model. Two implementations:
///  * [LocalStudioDataSource] — saves on this device and calls your model
///    server directly. For testing now, before the backend exists.
///  * [HttpStudioDataSource] — the FastAPI backend (which calls the model).
/// Chosen in core/di/providers.dart from AppConfig.useMock.
abstract interface class StudioDataSource {
  bool get isLocal;

  // Auth
  Future<UserProfile?> restoreSession();

  /// [asAdmin]: the Admin login tab — refused for accounts that aren't admins.
  Future<(UserProfile, String token)> signIn({required String email, required String password, required bool asAdmin});
  Future<void> signOut();
  Future<void> changePassword(String current, String next);

  /// The signed-in person's generations used and allowed.
  Future<UsageSummary> myUsage();

  // Reference projects
  Future<List<ReferenceProject>> projects();
  Future<ReferenceProject> importProject({required String name, required List<Attachment> files});
  Future<DesignProfile> designProfile(String projectId);
  Future<void> setWidgetReuse(String projectId, String widget, bool reuse);
  Future<void> deleteProject(String id);

  // Chats
  Future<List<Chat>> chats();
  /// [styleId]: build on a shared style instead of a reference project.
  Future<Chat> createChat({required String title, String? projectId, String? styleId, required InputKind input});
  Future<void> saveChat(Chat chat);
  Future<void> deleteChat(String id);

  /// Streams progress, then a final event with the reply and new revision.
  /// With [approval], builds from an approved plan (and its answers).
  Stream<GenerationEvent> generate({required Chat chat, required String prompt, List<Attachment> attachments, required LlmProvider provider, PlanApproval? approval});

  /// Reads the request, documents and screenshots. A proper request gets a plan
  /// with questions; a greeting or an unclear one gets a reply asking for more.
  /// Builds nothing. [chat] is the chat before this message.
  Future<PlanReply> plan({required Chat chat, required String prompt, List<Attachment> attachments, required LlmProvider provider});

  /// Reads an SRS / BRD and lists the screens it needs.
  Future<SrsAnalysis> analyseSrs({required Attachment document, required LlmProvider provider});

  // AI model providers (the API key is never returned)
  Future<LlmSettings> llmSettings();
  Future<LlmProvider> saveLlmProvider(LlmProvider p);
  Future<void> deleteLlmProvider(String id);
  Future<void> setActiveLlm(String id);
  Future<LlmTestResult> testLlm(LlmProvider p);
}
