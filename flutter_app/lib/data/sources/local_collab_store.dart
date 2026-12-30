import 'dart:convert';
import 'dart:math';

import '../../core/network/api_client.dart' show ApiException;
import '../models/models.dart';
import 'collab_data_source.dart';
import 'key_value_store.dart';
import 'local_admin_store.dart';

/// Shared styles, shares and comments for the demo accounts on this device.
/// Follows the same rules as the backend (backend/app/routers/collab.py), so
/// demo mode behaves like the server. Keys: nj.styles, nj.shares, nj.comments;
/// chats stay in nj.chats with their owner_id.
class LocalCollabStore implements CollabDataSource {
  LocalCollabStore(this._kv, this.accounts, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final KeyValueStore _kv;
  final LocalAdminStore accounts;
  final DateTime Function() _now;
  final _random = Random.secure();

  static const _kStyles = LocalAdminStore.kStyles, _kShares = LocalAdminStore.kShares, _kComments = LocalAdminStore.kComments;
  static const _kChats = LocalAdminStore.kChats, _kProjects = LocalAdminStore.kProjects;
  static String _kProfile(String id) => 'nj.profile.$id';

  static const styleMissing = 'That style wasn’t found.';
  static const chatMissing = 'That chat wasn’t found.';
  static const commentMissing = 'That comment wasn’t found.';
  static const ownChat = 'You already own this chat.';
  static const noAccount = 'No active account uses that email.';
  static const viewOnly = 'You can view this chat but not comment on it.';

  // ------------------------------------------------------------ storage

  Future<List<Map<String, dynamic>>> _list(String key) async {
    final s = await _kv.getString(key);
    if (s == null) return [];
    try {
      return [for (final e in jsonDecode(s) as List) Map<String, dynamic>.from(e as Map)];
    } on FormatException {
      return [];
    }
  }

  Future<void> _save(String key, List<Map<String, dynamic>> list) => _kv.setString(key, jsonEncode(list));

  String _iso() => _now().toUtc().toIso8601String();
  String _id(String prefix) => '$prefix${_now().microsecondsSinceEpoch.toRadixString(36)}${_random.nextInt(1 << 30).toRadixString(36)}';

  Future<UserProfile> _me() async => await accounts.currentUser() ?? (throw const ApiException('Please sign in.', statusCode: 401));

  Never _missing(String message) => throw ApiException(message, statusCode: 404);

  // ------------------------------------------------------------- styles

  bool _alive(Map<String, dynamic> s) => s['deleted_at'] == null;
  bool _visibleTo(Map<String, dynamic> s, UserProfile me) => _alive(s) && (s['owner_id'] == me.id || s['visibility'] == 'everyone');

  Future<DesignStyle> _style(Map<String, dynamic> s, {List<Map<String, dynamic>>? chats}) async {
    final all = chats ?? await _list(_kChats);
    final owner = await accounts.userById(s['owner_id'].toString());
    return DesignStyle.fromJson({
      ...s,
      'owner_name': owner?.name ?? '',
      'use_count': all.where((c) => c['style_id'] == s['id']).length,
    });
  }

  @override
  Future<List<DesignStyle>> styles() async {
    final me = await _me();
    final chats = await _list(_kChats);
    final rows = [for (final s in await _list(_kStyles)) if (_visibleTo(s, me)) s]
      ..sort((a, b) {
        final off = (b['is_official'] == true ? 1 : 0) - (a['is_official'] == true ? 1 : 0);
        return off != 0 ? off : b['updated_at'].toString().compareTo(a['updated_at'].toString());
      });
    return [for (final s in rows) await _style(s, chats: chats)];
  }

  @override
  Future<DesignStyle> publishStyle({required String name, String description = '', String? projectId, DesignProfile? profile, StyleVisibility visibility = StyleVisibility.private}) async {
    final me = await _me();
    if (name.trim().isEmpty) throw const ApiException('Give the style a name.', statusCode: 422);
    var json = profile?.toJson() ?? const <String, dynamic>{};
    if (projectId != null) {
      final p = (await _list(_kProjects)).where((p) => p['id'] == projectId && p['owner_id'] == me.id).firstOrNull;
      if (p == null) _missing('That project wasn’t found.');
      final saved = await _kv.getString(_kProfile(projectId));
      json = saved == null ? const {} : Map<String, dynamic>.from(jsonDecode(saved) as Map);
    }
    final row = {
      'id': _id('s'),
      'owner_id': me.id,
      'name': name.trim(),
      'description': description.trim(),
      'source_project_id': projectId,
      'profile': json,
      'version': 1,
      'visibility': visibility.name,
      'is_official': false,
      'created_at': _iso(),
      'updated_at': _iso(),
      'deleted_at': null,
    };
    await _save(_kStyles, [...await _list(_kStyles), row]);
    await accounts.logAudit(me, 'style.publish', name.trim(), visibility.name);
    return _style(row);
  }

  Future<(List<Map<String, dynamic>>, int)> _find(String id, bool Function(Map<String, dynamic>) allowed) async {
    final list = await _list(_kStyles);
    final i = list.indexWhere((s) => s['id'] == id && _alive(s) && allowed(s));
    if (i < 0) _missing(styleMissing);
    return (list, i);
  }

  @override
  Future<DesignStyle> updateStyle(String id, {String? name, String? description, StyleVisibility? visibility, DesignProfile? profile}) async {
    final me = await _me();
    final (list, i) = await _find(id, (s) => s['owner_id'] == me.id);
    final s = list[i];
    if (name != null && name.trim().isNotEmpty) s['name'] = name.trim();
    if (description != null) s['description'] = description.trim();
    if (visibility != null) {
      s['visibility'] = visibility.name;
      if (visibility == StyleVisibility.private) s['is_official'] = false;
    }
    if (profile != null) {
      final next = profile.toJson();
      if (jsonEncode(next) != jsonEncode(s['profile'])) {
        s['profile'] = next;
        s['version'] = ((s['version'] as num?)?.toInt() ?? 1) + 1;
      }
    }
    s['updated_at'] = _iso();
    await _save(_kStyles, list);
    return _style(s);
  }

  @override
  Future<void> deleteStyle(String id) async {
    final me = await _me();
    final (list, i) = await _find(id, (s) => s['owner_id'] == me.id || me.isAdmin);
    list[i]['deleted_at'] = _iso();
    await _save(_kStyles, list);
    await accounts.logAudit(me, 'style.delete', list[i]['name'].toString());
  }

  @override
  Future<DesignStyle> setOfficial(String id, bool official) async {
    final me = await _me();
    if (!me.isAdmin) throw const ApiException('Only admins can do this.', statusCode: 403);
    final (list, i) = await _find(id, (_) => true);
    if (official && list[i]['visibility'] != 'everyone') throw const ApiException('Only a style shared with everyone can be official.', statusCode: 422);
    list[i]['is_official'] = official;
    await _save(_kStyles, list);
    await accounts.logAudit(me, 'style.official', list[i]['name'].toString(), official ? 'official' : 'not official');
    return _style(list[i]);
  }

  /// The profile to generate with, and the style's name; null when the style
  /// is gone or no longer visible (the chat falls back to no reference).
  Future<(DesignProfile, String)?> profileFor(String styleId) async {
    final me = await _me();
    final s = (await _list(_kStyles)).where((s) => s['id'] == styleId && _visibleTo(s, me)).firstOrNull;
    if (s == null) return null;
    return (DesignProfile.fromJson(Map<String, dynamic>.from(s['profile'] as Map? ?? const {})), s['name'].toString());
  }

  /// Checks a style can be used for a new chat (throws 404 when not).
  Future<void> checkUsable(String styleId) async {
    if (await profileFor(styleId) == null) _missing(styleMissing);
  }

  /// Adds style_name and style_removed to stored chat JSON, as the server does.
  Future<List<Map<String, dynamic>>> decorate(List<Map<String, dynamic>> chats) async {
    if (!chats.any((c) => c['style_id'] != null)) return chats;
    final styles = {for (final s in await _list(_kStyles)) s['id']: s};
    return [
      for (final c in chats)
        if (c['style_id'] == null)
          c
        else
          {...c, 'style_name': styles[c['style_id']]?['name'] ?? '', 'style_removed': styles[c['style_id']] == null || !_alive(styles[c['style_id']]!)},
    ];
  }

  // ------------------------------------------------------------- shares

  /// The chat and my access to it: 'owner', 'comment' or 'view'; 404 otherwise.
  Future<(Map<String, dynamic>, SharePermission)> _access(String chatId, UserProfile me) async {
    final c = (await _list(_kChats)).where((c) => c['id'] == chatId).firstOrNull;
    if (c == null) _missing(chatMissing);
    if (c['owner_id'] == me.id) return (c, SharePermission.owner);
    final s = (await _list(_kShares)).where((s) => s['chat_id'] == chatId && s['user_id'] == me.id && s['revoked_at'] == null).firstOrNull;
    if (s == null) _missing(chatMissing);
    return (c, s['permission'] == 'comment' ? SharePermission.comment : SharePermission.view);
  }

  Future<Map<String, dynamic>> _ownChat(String chatId, UserProfile me) async {
    final (c, p) = await _access(chatId, me);
    if (p != SharePermission.owner) _missing(chatMissing);
    return c;
  }

  Future<ChatShare> _shareOut(Map<String, dynamic> s) async {
    final u = await accounts.userById(s['user_id'].toString());
    return ChatShare.fromJson({...s, 'email': u?.email ?? '', 'name': u?.name ?? ''});
  }

  @override
  Future<List<ChatShare>> shares(String chatId) async {
    final me = await _me();
    await _ownChat(chatId, me);
    return [for (final s in await _list(_kShares)) if (s['chat_id'] == chatId && s['revoked_at'] == null) await _shareOut(s)];
  }

  @override
  Future<ChatShare> share(String chatId, {required String email, required SharePermission permission}) async {
    final me = await _me();
    final chat = await _ownChat(chatId, me);
    if (permission == SharePermission.owner) throw const ApiException('Choose view or comment.', statusCode: 422);
    final target = await accounts.activeUserByEmail(email);
    if (LocalAdminStore.normalizeEmail(email) == me.email) throw const ApiException(ownChat, statusCode: 422);
    if (target == null) _missing(noAccount);
    final list = await _list(_kShares);
    var row = list.where((s) => s['chat_id'] == chatId && s['user_id'] == target.id && s['revoked_at'] == null).firstOrNull;
    if (row == null) {
      row = {'id': _id('sh'), 'chat_id': chatId, 'user_id': target.id, 'permission': permission.name, 'created_by': me.id, 'created_at': _iso(), 'revoked_at': null};
      list.add(row);
    } else {
      row['permission'] = permission.name;
    }
    await _save(_kShares, list);
    await accounts.logAudit(me, 'chat.share', target.email, '“${chat['title']}” · ${permission.name}');
    return _shareOut(row);
  }

  @override
  Future<void> unshare(String shareId) async {
    final me = await _me();
    final list = await _list(_kShares);
    final row = list.where((s) => s['id'] == shareId && s['revoked_at'] == null).firstOrNull;
    if (row == null) _missing('That share wasn’t found.');
    final chat = await _ownChat(row['chat_id'].toString(), me);
    row['revoked_at'] = _iso();
    await _save(_kShares, list);
    final u = await accounts.userById(row['user_id'].toString());
    await accounts.logAudit(me, 'chat.unshare', u?.email ?? '', '“${chat['title']}”');
  }

  @override
  Future<List<SharedChat>> sharedWithMe() async {
    final me = await _me();
    final chats = {for (final c in await decorate(await _list(_kChats))) c['id']: c};
    final out = <SharedChat>[];
    for (final s in await _list(_kShares)) {
      final c = chats[s['chat_id']];
      if (s['user_id'] != me.id || s['revoked_at'] != null || c == null) continue;
      final owner = await accounts.userById(c['owner_id'].toString());
      out.add(SharedChat.fromJson({...c, 'permission': s['permission'], 'owner_name': owner?.name ?? '', 'owner_email': owner?.email ?? ''}));
    }
    return out..sort((a, b) => b.chat.updated.compareTo(a.chat.updated));
  }

  @override
  Future<SharedChat> sharedChat(String chatId) async {
    final me = await _me();
    final (c, p) = await _access(chatId, me);
    final owner = await accounts.userById(c['owner_id'].toString());
    return SharedChat.fromJson({...(await decorate([c])).first, 'permission': p.name, 'owner_name': owner?.name ?? ''});
  }

  @override
  Future<Chat> fork(String chatId, {String? revision}) async {
    final me = await _me();
    final (c, _) = await _access(chatId, me);
    final source = Chat.fromJson(c);
    if (source.revisions.isEmpty) throw const ApiException('There is no screen to fork yet.', statusCode: 422);
    final rev = revision == null ? source.revisions.last : source.revisions.where((r) => r.id == revision).firstOrNull;
    if (rev == null) throw const ApiException('That revision wasn’t found.', statusCode: 422);
    final owner = await accounts.userById(c['owner_id'].toString());
    String? styleId = source.styleId;
    if (styleId != null && await profileFor(styleId) == null) styleId = null;
    final now = _now();
    final copy = Chat(
      id: _id('c'),
      title: '${source.title} (copy)',
      projectId: null, // their reference project isn't mine
      styleId: styleId,
      input: source.input,
      updated: now,
      messages: [ChatMessage(sender: Sender.ai, text: 'Copied from “${source.title}”, revision ${rev.id}. Ask for changes to make it yours.', revision: 'A')],
      revisions: [Revision(id: 'A', note: 'Forked from ${owner?.name ?? 'a colleague'}’s revision ${rev.id}', time: now, html: rev.html, model: rev.model, seconds: rev.seconds)],
    );
    await _save(_kChats, [{...copy.toJson(), 'owner_id': me.id}, ...await _list(_kChats)]);
    await accounts.logAudit(me, 'chat.fork', owner?.email ?? '', '“${source.title}” REV ${rev.id}');
    return copy;
  }

  // ----------------------------------------------------------- comments

  Future<ChatComment> _commentOut(Map<String, dynamic> cm) async {
    final a = await accounts.userById(cm['author_id'].toString());
    return ChatComment.fromJson({...cm, 'author_name': a?.name ?? '', 'resolved': cm['resolved_at'] != null});
  }

  @override
  Future<List<ChatComment>> comments(String chatId) async {
    final me = await _me();
    await _access(chatId, me);
    return [for (final cm in await _list(_kComments)) if (cm['chat_id'] == chatId && cm['deleted_at'] == null) await _commentOut(cm)];
  }

  @override
  Future<ChatComment> addComment(String chatId, {required String body, String? revision, String? parentId, double? x, double? y}) async {
    final me = await _me();
    final (_, p) = await _access(chatId, me);
    if (p == SharePermission.view) throw const ApiException(viewOnly, statusCode: 403);
    if (body.trim().isEmpty) throw const ApiException('Write something first.', statusCode: 422);
    final list = await _list(_kComments);
    if (parentId != null && !list.any((cm) => cm['id'] == parentId && cm['chat_id'] == chatId && cm['deleted_at'] == null)) _missing(commentMissing);
    final row = {
      'id': _id('cm'),
      'chat_id': chatId,
      'revision': revision,
      'parent_id': parentId,
      'author_id': me.id,
      'body': body.trim(),
      'x': x?.clamp(0.0, 1.0),
      'y': y?.clamp(0.0, 1.0),
      'resolved_at': null,
      'resolved_by': null,
      'created_at': _iso(),
      'deleted_at': null,
    };
    await _save(_kComments, [...list, row]);
    return _commentOut(row);
  }

  Future<(List<Map<String, dynamic>>, Map<String, dynamic>, Map<String, dynamic>)> _comment(String id, UserProfile me) async {
    final list = await _list(_kComments);
    final cm = list.where((c) => c['id'] == id && c['deleted_at'] == null).firstOrNull;
    if (cm == null) _missing(commentMissing);
    final (chat, _) = await _access(cm['chat_id'].toString(), me);
    return (list, cm, chat);
  }

  @override
  Future<ChatComment> setResolved(String commentId, bool resolved) async {
    final me = await _me();
    final (list, cm, chat) = await _comment(commentId, me);
    if (me.id != chat['owner_id'] && me.id != cm['author_id']) {
      throw const ApiException('Only the chat owner or the comment’s author can do this.', statusCode: 403);
    }
    cm['resolved_at'] = resolved ? _iso() : null;
    cm['resolved_by'] = resolved ? me.id : null;
    await _save(_kComments, list);
    return _commentOut(cm);
  }

  @override
  Future<void> deleteComment(String commentId) async {
    final me = await _me();
    final (list, cm, _) = await _comment(commentId, me);
    if (cm['author_id'] != me.id) throw const ApiException('Only the author can delete a comment.', statusCode: 403);
    cm['deleted_at'] = _iso();
    await _save(_kComments, list);
  }

  // ---------------------------------------------------------- approvals

  static const _kApprovals = 'nj.approvals';

  /// The HTML of a revision: when it changes, it isn't what was approved.
  String? _page(Map<String, dynamic> chat, Object? revision) =>
      [for (final r in chat['revisions'] as List? ?? const []) if ((r as Map)['id'] == revision) '${r['html']}'].firstOrNull;

  Future<List<Approval>> _approvalsOf(Map<String, dynamic> chat, UserProfile me) async => [
        for (final a in await _list(_kApprovals))
          if (a['chat_id'] == chat['id'] && a['seal'] == _page(chat, a['revision'])?.hashCode)
            Approval.fromJson({...a, 'name': (await accounts.userById(a['user_id'].toString()))?.name ?? '', 'mine': a['user_id'] == me.id}),
      ];

  @override
  Future<List<Approval>> approvals(String chatId) async {
    final me = await _me();
    return _approvalsOf((await _access(chatId, me)).$1, me);
  }

  @override
  Future<List<Approval>> approve(String chatId, String revision, {required bool approved}) async {
    final me = await _me();
    final (chat, p) = await _access(chatId, me);
    if (p == SharePermission.view) throw const ApiException('You can view this chat but not approve its screens.', statusCode: 403);
    final page = _page(chat, revision);
    if (page == null) _missing('That revision wasn’t found.');
    await _save(_kApprovals, [
      for (final a in await _list(_kApprovals)) if (a['chat_id'] != chatId || a['revision'] != revision || a['user_id'] != me.id) a,
      if (approved) {'chat_id': chatId, 'revision': revision, 'user_id': me.id, 'at': _iso(), 'seal': page.hashCode},
    ]);
    return _approvalsOf(chat, me);
  }
}
