import '../models/models.dart';
import '../sources/collab_data_source.dart';

/// Shared styles, shared chats and comments.
class CollabRepository {
  CollabRepository(this._source);
  final CollabDataSource _source;

  Future<List<DesignStyle>> styles() => _source.styles();
  Future<DesignStyle> publish({required String name, String description = '', required String projectId, StyleVisibility visibility = StyleVisibility.private}) =>
      _source.publishStyle(name: name, description: description, projectId: projectId, visibility: visibility);
  Future<DesignStyle> update(String id, {String? name, String? description, StyleVisibility? visibility}) =>
      _source.updateStyle(id, name: name, description: description, visibility: visibility);
  Future<void> deleteStyle(String id) => _source.deleteStyle(id);
  Future<DesignStyle> setOfficial(String id, bool official) => _source.setOfficial(id, official);

  Future<List<ChatShare>> shares(String chatId) => _source.shares(chatId);
  Future<ChatShare> share(String chatId, String email, SharePermission permission) => _source.share(chatId, email: email, permission: permission);
  Future<void> unshare(String shareId) => _source.unshare(shareId);

  Future<List<SharedChat>> sharedWithMe() => _source.sharedWithMe();
  Future<SharedChat> sharedChat(String chatId) => _source.sharedChat(chatId);
  Future<Chat> fork(String chatId, {String? revision}) => _source.fork(chatId, revision: revision);

  Future<List<ChatComment>> comments(String chatId) => _source.comments(chatId);
  Future<ChatComment> comment(String chatId, String body, {String? revision, String? parentId, double? x, double? y}) =>
      _source.addComment(chatId, body: body, revision: revision, parentId: parentId, x: x, y: y);
  Future<ChatComment> setResolved(String commentId, bool resolved) => _source.setResolved(commentId, resolved);
  Future<void> deleteComment(String commentId) => _source.deleteComment(commentId);

  Future<List<Approval>> approvals(String chatId) => _source.approvals(chatId);
  Future<List<Approval>> approve(String chatId, String revision, {required bool approved}) => _source.approve(chatId, revision, approved: approved);
}
