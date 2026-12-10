import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// Conversations, generations and revisions.
class ChatRepository {
  ChatRepository(this._source);
  final StudioDataSource _source;

  Future<List<Chat>> chats() => _source.chats();

  Future<Chat> create({required String prompt, required String projectId, required InputKind input}) =>
      _source.createChat(title: titleFrom(prompt), projectId: projectId, input: input);

  Future<void> rename(String id, String title) => _source.updateChat(id, title: title);
  Future<void> setArchived(String id, bool archived) => _source.updateChat(id, archived: archived);
  Future<void> delete(String id) => _source.deleteChat(id);

  Stream<GenerationEvent> generate({required String chatId, required String prompt, String? selectedComponent, SummaryLayout? currentLayout, String? providerId}) =>
      _source.generate(chatId: chatId, prompt: prompt, selectedComponent: selectedComponent, currentLayout: currentLayout, providerId: providerId);

  Future<Revision> restore(String chatId, String revisionId) => _source.restoreRevision(chatId, revisionId);

  /// First few words of the prompt make the chat title.
  static String titleFrom(String prompt) {
    final words = prompt.trim().split(RegExp(r'\s+'));
    final t = words.take(5).join(' ');
    return words.length > 5 ? '$t…' : t;
  }
}
