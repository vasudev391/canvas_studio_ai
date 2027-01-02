import 'dart:typed_data';

import '../../services/project_scanner.dart';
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

  /// Whether new people may ask for an account. A super admin decides.
  Future<bool> signupOpen();

  /// True only in the hosted test build while this browser has no account:
  /// the sign-in page then offers to create the admin account.
  Future<bool> firstAccountFree();

  /// Asks for an account. An admin approves it before the first sign-in.
  Future<void> signUp({required String name, required String email, required String password, String department = '', String reason = ''});
  Future<void> signOut();
  Future<void> changePassword(String current, String next);

  /// The signed-in person's generations used and allowed.
  Future<UsageSummary> myUsage();

  // Reference projects
  Future<List<ReferenceProject>> projects();
  /// Saves what was read from a project folder: a new project, or the newest
  /// design of project [id]. "Don't reuse" choices stay.
  Future<ReferenceProject> saveProject({String? id, required String name, required ProjectScan scan});
  /// The Dart files of a Git repository. Only the server can copy one.
  Future<({String name, List<ProjectFile> files})> cloneProject({required String url, required String branch, required String token});
  Future<DesignProfile> designProfile(String projectId);
  Future<void> setWidgetReuse(String projectId, String widget, bool reuse);
  Future<void> deleteProject(String id);

  // Chats
  /// May leave the HTML of the screens out (see [Chat.partial]).
  Future<List<Chat>> chats();

  /// One chat with everything in it.
  Future<Chat> chat(String id);
  /// [styleId]: build on a shared style instead of a reference project.
  Future<Chat> createChat({required String title, String? projectId, String? styleId, required InputKind input});

  /// What the chat's next answers follow: a project, a shared style, or nothing.
  Future<Chat> setReference(Chat chat, {String? projectId, String? styleId});
  Future<void> saveChat(Chat chat);

  /// Adds a new revision with the HTML of an old one, and returns it.
  Future<Revision> restoreRevision(Chat chat, String revisionId);

  /// Puts the reference design's nearest values into the newest screen, where
  /// the design check found others. No model is asked.
  Future<({String reply, Revision revision})> fixDesign(String chatId);

  /// Compares the newest screens with the files of the chat. The answer is a
  /// message that SrsReport reads.
  Future<({String id, String reply})> checkRequirements(String chatId, LlmProvider provider);
  Future<void> deleteChat(String id);

  /// The Flutter code of a screen, made by the model from its HTML. Changes no
  /// screen, adds no message and isn't saved with the chat.
  Future<FlutterCode> flutterCode({required Chat chat, required Revision revision, required LlmProvider provider});

  /// Streams progress, then a final event with the reply and new revision.
  /// With [approval], builds from an approved plan (and its answers).
  /// [edit]: what my last message said; this one takes its place.
  Stream<GenerationEvent> generate({required Chat chat, required String prompt, List<Attachment> attachments, required LlmProvider provider, PlanApproval? approval, bool retry, String? edit});

  /// How far the server is with this chat; null when it isn't working on it.
  /// [seen]: how many finished screens are here already.
  Future<WorkProgress?> progress(String chatId, {int seen});

  /// Ends the work in this chat. Returns whether there was any.
  Future<bool> stop(String chatId);

  /// Reads the request, documents and screenshots. A proper request gets a plan
  /// with questions; a greeting or an unclear one gets a reply asking for more.
  /// Builds nothing. [chat] is the chat before this message.
  /// [findings]: what was found in the files, to show with the answer.
  Future<PlanReply> plan({required Chat chat, required String prompt, List<Attachment> attachments, required LlmProvider provider, List<Finding> findings, bool retry, String? edit});

  /// The text of each page, when the server can read PDFs better than the app.
  Future<List<String>?> pdfPages(Attachment pdf);

  /// Explains one part of an attached file: a tab, some pages, pictures (PNG).
  Future<String> readPart({required Chat chat, required String title, required String text, required List<Uint8List> pictures, required LlmProvider provider});

  /// Reads an SRS / BRD and lists the screens it needs.
  Future<SrsAnalysis> analyseSrs({required Attachment document, required LlmProvider provider});

  // AI model providers (the API key is never returned)
  Future<LlmSettings> llmSettings();
  Future<LlmProvider> saveLlmProvider(LlmProvider p);
  Future<void> deleteLlmProvider(String id);
  Future<void> setActiveLlm(String id);
  Future<LlmTestResult> testLlm(LlmProvider p);

  /// The models this address and key give, without asking one anything.
  Future<LlmTestResult> listLlmModels(LlmProvider p);
  Future<GoogleSignIn> googleSignIn();

  /// Opens Google's page on the computer that runs the server.
  Future<void> startGoogleSignIn();
}
