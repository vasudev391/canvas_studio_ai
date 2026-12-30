import '../../core/network/api_client.dart';
import '../models/models.dart';
import 'collab_data_source.dart';

/// Collaboration through the backend. Paths match backend/app/routers/collab.py.
class HttpCollabDataSource implements CollabDataSource {
  HttpCollabDataSource(this._api);
  final ApiClient _api;

  List<Map<String, dynamic>> _list(dynamic body, String key) => [for (final e in (body as Map)[key] as List? ?? const []) Map<String, dynamic>.from(e as Map)];
  Map<String, dynamic> _map(dynamic body) => Map<String, dynamic>.from(body as Map);

  @override
  Future<List<DesignStyle>> styles() async => [for (final j in _list(await _api.get('/api/styles'), 'styles')) DesignStyle.fromJson(j)];

  @override
  Future<DesignStyle> publishStyle({required String name, String description = '', String? projectId, DesignProfile? profile, StyleVisibility visibility = StyleVisibility.private}) async =>
      DesignStyle.fromJson(_map(await _api.post('/api/styles', body: {
        'name': name,
        'description': description,
        'source_project_id': projectId,
        if (profile != null) 'profile': profile.toJson(),
        'visibility': visibility.name,
      })));

  @override
  Future<DesignStyle> updateStyle(String id, {String? name, String? description, StyleVisibility? visibility, DesignProfile? profile}) async =>
      DesignStyle.fromJson(_map(await _api.patch('/api/styles/$id', body: {
        if (name != null) 'name': name,
        if (description != null) 'description': description,
        if (visibility != null) 'visibility': visibility.name,
        if (profile != null) 'profile': profile.toJson(),
      })));

  @override
  Future<void> deleteStyle(String id) => _api.delete('/api/styles/$id');

  @override
  Future<DesignStyle> setOfficial(String id, bool official) async =>
      DesignStyle.fromJson(_map(await _api.put('/api/admin/styles/$id/official', body: {'official': official})));

  @override
  Future<List<ChatShare>> shares(String chatId) async => [for (final j in _list(await _api.get('/api/chats/$chatId/shares'), 'shares')) ChatShare.fromJson(j)];

  @override
  Future<ChatShare> share(String chatId, {required String email, required SharePermission permission}) async =>
      ChatShare.fromJson(_map(await _api.post('/api/chats/$chatId/shares', body: {'email': email, 'permission': permission.name})));

  @override
  Future<void> unshare(String shareId) => _api.delete('/api/shares/$shareId');

  @override
  Future<List<SharedChat>> sharedWithMe() async => [for (final j in _list(await _api.get('/api/shared-with-me'), 'chats')) SharedChat.fromJson(j)];

  @override
  Future<SharedChat> sharedChat(String chatId) async => SharedChat.fromJson(_map(await _api.get('/api/shared/$chatId')));

  @override
  Future<Chat> fork(String chatId, {String? revision}) async => Chat.fromJson(_map(await _api.post('/api/chats/$chatId/fork', body: {'revision': revision})));

  @override
  Future<List<ChatComment>> comments(String chatId) async => [for (final j in _list(await _api.get('/api/chats/$chatId/comments'), 'comments')) ChatComment.fromJson(j)];

  @override
  Future<ChatComment> addComment(String chatId, {required String body, String? revision, String? parentId, double? x, double? y}) async =>
      ChatComment.fromJson(_map(await _api.post('/api/chats/$chatId/comments', body: {'body': body, 'revision': revision, 'parent_id': parentId, 'x': x, 'y': y})));

  @override
  Future<ChatComment> setResolved(String commentId, bool resolved) async =>
      ChatComment.fromJson(_map(await _api.post('/api/comments/$commentId/${resolved ? 'resolve' : 'reopen'}')));

  @override
  Future<void> deleteComment(String commentId) => _api.delete('/api/comments/$commentId');

  @override
  Future<List<Approval>> approvals(String chatId) async => [for (final j in _list(await _api.get('/api/chats/$chatId/approvals'), 'approvals')) Approval.fromJson(j)];

  @override
  Future<List<Approval>> approve(String chatId, String revision, {required bool approved}) async =>
      [for (final j in _list(await _api.post('/api/chats/$chatId/approvals', body: {'revision': revision, 'approved': approved}), 'approvals')) Approval.fromJson(j)];
}
