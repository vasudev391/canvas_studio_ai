import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/config/dev_accounts.dart';
import 'package:nj_ui_studio/core/network/api_client.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';
import 'package:nj_ui_studio/data/sources/local_collab_store.dart';

// Demo-mode collaboration follows the same rules as the backend
// (backend/tests/test_collab.py). Cat Deo is a user, John Deo an admin.

const adminEmail = 'johndeo@gmail.com';
const userEmail = 'catdeo@gmail.com';
const adminPw = 'Test-Admin-Pass1!';
const userPw = 'Test-User-Pass1!';

class Demo {
  Demo() {
    accounts = LocalAdminStore(kv, seed: const DevAccounts(adminEmail: adminEmail, adminPassword: adminPw, userEmail: userEmail, userPassword: userPw));
    collab = LocalCollabStore(kv, accounts);
  }
  final kv = MemoryStore();
  late final LocalAdminStore accounts;
  late final LocalCollabStore collab;

  Future<UserProfile> asCat() async {
    await accounts.signOut();
    return accounts.signIn(email: userEmail, password: userPw, asAdmin: false);
  }

  Future<UserProfile> asJohn() async {
    await accounts.signOut();
    return accounts.signIn(email: adminEmail, password: adminPw, asAdmin: false);
  }

  /// A project with a profile, owned by the signed-in person.
  Future<String> project() async {
    final me = (await accounts.currentUser())!;
    await kv.setString(LocalAdminStore.kProjects, jsonEncode([
      {'id': 'p1', 'name': 'Partner app', 'owner_id': me.id, 'state_management': 'Riverpod', 'widget_count': 1, 'files': 3},
    ]));
    await kv.setString('nj.profile.p1', jsonEncode({
      'colors': [{'name': 'Partner blue', 'hex': '#0A5CFF'}],
      'type': [],
      'spacing': [8, 16],
      'radii': [8],
      'font_family': 'Figtree',
      'widgets': [{'name': 'NjCard', 'kind': 'card', 'uses': 4, 'reuse': true}],
    }));
    return 'p1';
  }

  /// A chat with one revision, owned by the signed-in person.
  Future<String> chat({String? styleId}) async {
    final me = (await accounts.currentUser())!;
    final chat = Chat(
      id: 'c1',
      title: 'Loan form',
      projectId: null,
      styleId: styleId,
      input: InputKind.prompt,
      updated: DateTime.utc(2026, 12, 10),
      messages: const [],
      revisions: [Revision(id: 'A', note: 'first', time: DateTime.utc(2026, 12, 10), html: '<h1>Login</h1>')],
    );
    await kv.setString(LocalAdminStore.kChats, jsonEncode([{...chat.toJson(), 'owner_id': me.id}]));
    return 'c1';
  }
}

Future<String> messageOf(Future<Object?> f) async {
  try {
    await f;
  } on ApiException catch (e) {
    return e.message;
  }
  return 'no error';
}

void main() {
  test('publishing copies the project profile; private styles stay private', () async {
    final d = Demo();
    await d.asCat();
    final s = await d.collab.publishStyle(name: 'Partner look', projectId: await d.project());
    expect(s.profile.colors.single.hex, '#0A5CFF');
    expect(s.ownerName, 'Cat Deo');
    expect(s.version, 1);

    await d.asJohn();
    expect(await d.collab.styles(), isEmpty);
    expect(await d.collab.profileFor(s.id), isNull);

    await d.asCat();
    await d.collab.updateStyle(s.id, visibility: StyleVisibility.everyone);
    await d.asJohn();
    expect((await d.collab.styles()).single.name, 'Partner look');
  });

  test('only the owner edits; a profile change bumps the version', () async {
    final d = Demo();
    await d.asCat();
    final s = await d.collab.publishStyle(name: 'Look', projectId: await d.project(), visibility: StyleVisibility.everyone);
    expect((await d.collab.updateStyle(s.id, name: 'Look 2')).version, 1);
    expect((await d.collab.updateStyle(s.id, profile: DesignProfile.empty)).version, 2);
    await d.asJohn();
    expect(await messageOf(d.collab.updateStyle(s.id, name: 'Mine')), LocalCollabStore.styleMissing);
  });

  test('official is admin-only, needs everyone, and lists first', () async {
    final d = Demo();
    await d.asCat();
    final project = await d.project();
    final a = await d.collab.publishStyle(name: 'A', projectId: project, visibility: StyleVisibility.everyone);
    final b = await d.collab.publishStyle(name: 'B', projectId: project);
    expect(await messageOf(d.collab.setOfficial(a.id, true)), 'Only admins can do this.');
    await d.asJohn();
    expect(await messageOf(d.collab.setOfficial(b.id, true)), 'Only a style shared with everyone can be official.');
    await d.collab.setOfficial(a.id, true);
    expect((await d.accounts.audit()).any((e) => e.action == 'style.official'), isTrue);
    await d.asCat();
    await d.collab.updateStyle(b.id, visibility: StyleVisibility.everyone);
    final list = await d.collab.styles();
    expect(list.first.id, a.id);
    expect(list.first.isOfficial, isTrue);
  });

  test('a deleted style marks its chats as removed', () async {
    final d = Demo();
    await d.asCat();
    final s = await d.collab.publishStyle(name: 'Look', projectId: await d.project());
    await d.chat(styleId: s.id);
    expect((await d.collab.styles()).single.useCount, 1);
    await d.collab.deleteStyle(s.id);
    final chats = await d.collab.decorate(await d.kv.getString(LocalAdminStore.kChats).then((v) => [for (final e in jsonDecode(v!) as List) Map<String, dynamic>.from(e as Map)]));
    expect(Chat.fromJson(chats.single).styleRemoved, isTrue);
  });

  test('share rules: not yourself, only active accounts, owner only', () async {
    final d = Demo();
    await d.asCat();
    final chat = await d.chat();
    expect(await messageOf(d.collab.share(chat, email: ' CATDEO@gmail.com', permission: SharePermission.view)), LocalCollabStore.ownChat);
    expect(await messageOf(d.collab.share(chat, email: 'nobody@njgroup.in', permission: SharePermission.view)), LocalCollabStore.noAccount);

    final s = await d.collab.share(chat, email: ' JohnDeo@Gmail.com ', permission: SharePermission.view);
    expect(s.name, 'John Deo');
    await d.collab.share(chat, email: adminEmail, permission: SharePermission.comment);
    expect((await d.collab.shares(chat)).single.permission, SharePermission.comment);

    await d.asJohn();
    expect(await messageOf(d.collab.shares(chat)), LocalCollabStore.chatMissing);
  });

  test('view-only can read but not comment; unshare removes access', () async {
    final d = Demo();
    await d.asCat();
    final chat = await d.chat();
    final s = await d.collab.share(chat, email: adminEmail, permission: SharePermission.view);

    await d.asJohn();
    final mine = await d.collab.sharedWithMe();
    expect(mine.single.ownerName, 'Cat Deo');
    expect((await d.collab.sharedChat(chat)).chat.revisions.single.html, '<h1>Login</h1>');
    expect(await messageOf(d.collab.addComment(chat, body: 'hi')), LocalCollabStore.viewOnly);

    await d.asCat();
    await d.collab.unshare(s.id);
    await d.asJohn();
    expect(await d.collab.sharedWithMe(), isEmpty);
    expect(await messageOf(d.collab.sharedChat(chat)), LocalCollabStore.chatMissing);
  });

  test('fork copies one revision into my own chat', () async {
    final d = Demo();
    await d.asCat();
    final chat = await d.chat();
    await d.asJohn();
    expect(await messageOf(d.collab.fork(chat)), LocalCollabStore.chatMissing);

    await d.asCat();
    await d.collab.share(chat, email: adminEmail, permission: SharePermission.view);
    await d.asJohn();
    final me = (await d.accounts.currentUser())!;
    final copy = await d.collab.fork(chat, revision: 'A');
    expect(copy.title, 'Loan form (copy)');
    expect(copy.revisions.single.html, '<h1>Login</h1>');
    final stored = jsonDecode((await d.kv.getString(LocalAdminStore.kChats))!) as List;
    expect(stored.where((c) => c['owner_id'] == me.id).single['id'], copy.id);
  });

  test('comments: reply, resolve by owner, reopen by author, delete by author only', () async {
    final d = Demo();
    await d.asCat();
    final chat = await d.chat();
    await d.collab.share(chat, email: adminEmail, permission: SharePermission.comment);

    await d.asJohn();
    final first = await d.collab.addComment(chat, body: 'Make the CTA bigger', revision: 'A', x: 0.5, y: 0.9);
    expect(first.authorName, 'John Deo');
    expect(first.pinned, isTrue);
    expect(await messageOf(d.collab.addComment(chat, body: '   ')), 'Write something first.');

    await d.asCat();
    await d.collab.addComment(chat, body: 'Agreed', parentId: first.id);
    expect((await d.collab.setResolved(first.id, true)).resolved, isTrue);
    expect(await messageOf(d.collab.deleteComment(first.id)), 'Only the author can delete a comment.');

    await d.asJohn();
    expect((await d.collab.setResolved(first.id, false)).resolved, isFalse);
    await d.collab.deleteComment(first.id);

    await d.asCat();
    expect((await d.collab.comments(chat)).map((c) => c.body), ['Agreed']);
  });

  test('open comments become one numbered prompt', () {
    final t = DateTime.utc(2026, 12, 10);
    final prompt = commentsToPrompt([
      ChatComment(id: '1', chatId: 'c', authorId: 'u', authorName: 'N', body: 'Bigger CTA', x: 0.5, y: 0.9, created: t),
      ChatComment(id: '2', chatId: 'c', authorId: 'u', authorName: 'N', body: ' Use NjCard ', created: t),
    ]);
    expect(prompt, contains('1. Bigger CTA (near 50% across, 90% down)'));
    expect(prompt, contains('2. Use NjCard\n'));
    expect(prompt, endsWith('Keep everything else the same.'));
  });
}
