import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// Conversations, generations, revisions and SRS reading.
class ChatRepository {
  ChatRepository(this._source);
  final StudioDataSource _source;

  Future<List<Chat>> chats() => _source.chats();

  Future<Chat> create({required String prompt, String? projectId, String? styleId, required InputKind input}) =>
      _source.createChat(title: titleFrom(prompt), projectId: projectId, styleId: styleId, input: input);

  Future<void> save(Chat chat) => _source.saveChat(chat);
  Future<void> delete(String id) => _source.deleteChat(id);

  Stream<GenerationEvent> generate({required Chat chat, required String prompt, List<Attachment> attachments = const [], required LlmProvider provider, PlanApproval? approval}) =>
      _source.generate(chat: chat, prompt: prompt, attachments: attachments, provider: provider, approval: approval);

  Future<(String?, DesignPlan)> plan({required Chat chat, required String prompt, List<Attachment> attachments = const [], required LlmProvider provider}) =>
      _source.plan(chat: chat, prompt: prompt, attachments: attachments, provider: provider);

  Future<SrsAnalysis> analyseSrs({required Attachment document, required LlmProvider provider}) => _source.analyseSrs(document: document, provider: provider);

  /// First few words of the prompt make the chat title.
  static String titleFrom(String prompt) {
    final words = prompt.trim().split(RegExp(r'\s+'));
    final t = words.take(5).join(' ');
    return t.isEmpty ? 'New screen' : (words.length > 5 ? '$t…' : t);
  }
}
