import 'dart:typed_data';

import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// Conversations, generations, revisions and SRS reading.
class ChatRepository {
  ChatRepository(this._source);
  final StudioDataSource _source;

  Future<List<Chat>> chats() => _source.chats();
  Future<Chat> chat(String id) => _source.chat(id);
  Future<Revision> restore(Chat chat, String revisionId) => _source.restoreRevision(chat, revisionId);
  Future<({String reply, Revision revision})> fixDesign(String chatId) => _source.fixDesign(chatId);
  Future<({String id, String reply})> checkRequirements(String chatId, LlmProvider provider) => _source.checkRequirements(chatId, provider);
  Future<FlutterCode> flutterCode({required Chat chat, required Revision revision, required LlmProvider provider}) => _source.flutterCode(chat: chat, revision: revision, provider: provider);

  Future<Chat> create({required String prompt, String? projectId, String? styleId, required InputKind input}) =>
      _source.createChat(title: titleFrom(prompt), projectId: projectId, styleId: styleId, input: input);

  Future<Chat> setReference(Chat chat, {String? projectId, String? styleId}) => _source.setReference(chat, projectId: projectId, styleId: styleId);

  Future<void> save(Chat chat) => _source.saveChat(chat);
  Future<void> delete(String id) => _source.deleteChat(id);

  Stream<GenerationEvent> generate({required Chat chat, required String prompt, List<Attachment> attachments = const [], required LlmProvider provider, PlanApproval? approval, bool retry = false, String? edit}) =>
      _source.generate(chat: chat, prompt: prompt, attachments: attachments, provider: provider, approval: approval, retry: retry, edit: edit);

  Future<WorkProgress?> progress(String chatId, {int seen = 0}) => _source.progress(chatId, seen: seen);
  Future<bool> stop(String chatId) => _source.stop(chatId);

  Future<PlanReply> plan({required Chat chat, required String prompt, List<Attachment> attachments = const [], required LlmProvider provider, List<Finding> findings = const [], bool retry = false, String? edit}) =>
      _source.plan(chat: chat, prompt: prompt, attachments: attachments, provider: provider, findings: findings, retry: retry, edit: edit);

  Future<List<String>?> pdfPages(Attachment pdf) => _source.pdfPages(pdf);

  Future<String> readPart({required Chat chat, required String title, required String text, required List<Uint8List> pictures, required LlmProvider provider}) =>
      _source.readPart(chat: chat, title: title, text: text, pictures: pictures, provider: provider);

  Future<SrsAnalysis> analyseSrs({required Attachment document, required LlmProvider provider}) => _source.analyseSrs(document: document, provider: provider);

  /// First few words of the prompt make the chat title.
  static String titleFrom(String prompt) {
    final words = prompt.trim().split(RegExp(r'\s+'));
    final t = words.take(5).join(' ');
    return t.isEmpty ? 'New screen' : (words.length > 5 ? '$t…' : t);
  }
}
