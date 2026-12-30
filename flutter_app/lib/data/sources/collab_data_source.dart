import '../models/models.dart';

/// Shared styles, shared chats and comments. Two implementations:
///  * [LocalCollabStore] — the demo accounts on this device (local mode).
///  * [HttpCollabDataSource] — the backend's /api/styles, /api/shared… routes.
abstract interface class CollabDataSource {
  // Styles
  /// Mine and everyone's, official ones first.
  Future<List<DesignStyle>> styles();

  /// Publishes [projectId]'s design profile (or [profile] when no project).
  Future<DesignStyle> publishStyle({required String name, String description = '', String? projectId, DesignProfile? profile, StyleVisibility visibility = StyleVisibility.private});
  Future<DesignStyle> updateStyle(String id, {String? name, String? description, StyleVisibility? visibility, DesignProfile? profile});
  Future<void> deleteStyle(String id);

  /// Admins only.
  Future<DesignStyle> setOfficial(String id, bool official);

  // Sharing (owner only)
  Future<List<ChatShare>> shares(String chatId);
  Future<ChatShare> share(String chatId, {required String email, required SharePermission permission});
  Future<void> unshare(String shareId);

  // Shared with me
  Future<List<SharedChat>> sharedWithMe();
  Future<SharedChat> sharedChat(String chatId);

  /// Copies one revision (latest when null) into a new chat of mine.
  Future<Chat> fork(String chatId, {String? revision});

  // Comments (owner and colleagues who can comment)
  Future<List<ChatComment>> comments(String chatId);
  Future<ChatComment> addComment(String chatId, {required String body, String? revision, String? parentId, double? x, double? y});
  Future<ChatComment> setResolved(String commentId, bool resolved);
  Future<void> deleteComment(String commentId);

  // Approvals (seen by everyone with the chat, given by whoever can comment)
  /// Of the versions that haven't changed since.
  Future<List<Approval>> approvals(String chatId);

  /// Gives my approval, or takes it back. Returns all that are left.
  Future<List<Approval>> approve(String chatId, String revision, {required bool approved});
}
