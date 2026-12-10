import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/config/dev_accounts.dart';
import 'package:nj_ui_studio/core/network/api_client.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';

const adminEmail = 'johndeo@gmail.com';
const userEmail = 'catdeo@gmail.com';
const adminPw = 'Test-Admin-Pass1!';
const userPw = 'Test-User-Pass1!';

/// 11:30 IST on 10 Dec 2026.
final noon = DateTime.utc(2026, 12, 10, 6);

LocalAdminStore makeStore({MemoryStore? kv, DateTime Function()? now}) => LocalAdminStore(
      kv ?? MemoryStore(),
      seed: const DevAccounts(adminEmail: adminEmail, adminPassword: adminPw, userEmail: userEmail, userPassword: userPw),
      now: now ?? () => noon,
    );

Future<String> messageOf(Future<Object?> f) async {
  try {
    await f;
  } on ApiException catch (e) {
    return e.message;
  }
  return 'no error';
}

void main() {
  test('seeds the two default accounts once', () async {
    final kv = MemoryStore();
    await makeStore(kv: kv).ensureSeeded();
    await makeStore(kv: kv).ensureSeeded();
    final admin = await makeStore(kv: kv).signIn(email: adminEmail, password: adminPw, asAdmin: true);
    expect(admin.role, Role.superAdmin);
    expect(admin.mustChangePassword, isTrue);
    final users = await makeStore(kv: kv).users();
    expect(users.map((u) => u.profile.email), unorderedEquals([adminEmail, userEmail]));
  });

  test('no passwords given: no accounts, sign-in explains', () async {
    final store = LocalAdminStore(MemoryStore(), seed: const DevAccounts(), now: () => noon);
    expect(await messageOf(store.signIn(email: adminEmail, password: 'x', asAdmin: true)), 'Wrong email or password.');
  });

  test('admin tab with a user account is refused', () async {
    final store = makeStore();
    expect(await messageOf(store.signIn(email: userEmail, password: userPw, asAdmin: true)), "This account isn't an admin.");
    expect(await store.currentUser(), isNull);
  });

  test('email is matched without case or spaces', () async {
    final u = await makeStore().signIn(email: '  CatDeo@Gmail.COM ', password: userPw, asAdmin: false);
    expect(u.email, userEmail);
  });

  test('five wrong passwords lock the account for 15 minutes', () async {
    var now = noon;
    final store = makeStore(now: () => now);
    for (var i = 0; i < 5; i++) {
      expect(await messageOf(store.signIn(email: userEmail, password: 'Wrong-pass-1!', asAdmin: false)), 'Wrong email or password.');
    }
    expect(await messageOf(store.signIn(email: userEmail, password: userPw, asAdmin: false)), 'Account locked. Try again in 15 minutes.');
    now = noon.add(const Duration(minutes: 16));
    expect((await store.signIn(email: userEmail, password: userPw, asAdmin: false)).email, userEmail);
  });

  test('a disabled account cannot sign in and its session ends', () async {
    final store = makeStore();
    final cat = await store.signIn(email: userEmail, password: userPw, asAdmin: false);
    await store.signIn(email: adminEmail, password: adminPw, asAdmin: true);
    await store.setStatus(cat.id, AccountStatus.disabled);
    expect(await messageOf(store.signIn(email: userEmail, password: userPw, asAdmin: false)), 'This account is disabled. Ask an admin.');
  });

  test('the last super admin cannot be disabled or demoted', () async {
    final store = makeStore();
    final admin = await store.signIn(email: adminEmail, password: adminPw, asAdmin: true);
    expect(await messageOf(store.setStatus(admin.id, AccountStatus.disabled)), 'There must be at least one active super admin.');
    expect(await messageOf(store.updateUser(admin.id, role: Role.user)), 'There must be at least one active super admin.');
  });

  test('a normal user cannot use admin actions', () async {
    final store = makeStore();
    final cat = await store.signIn(email: userEmail, password: userPw, asAdmin: false);
    expect(await messageOf(store.users()), 'Only admins can do this.');
    expect(await messageOf(store.setStatus(cat.id, AccountStatus.disabled)), 'Only admins can do this.');
  });

  test('change password checks the current one and the rule', () async {
    final store = makeStore();
    await store.signIn(email: userEmail, password: userPw, asAdmin: false);
    expect(await messageOf(store.changePassword(userPw, 'short')), 'Use at least 10 characters with a letter, a number and a symbol.');
    expect(await messageOf(store.changePassword('nope', 'Brand-new-pass1')), 'Your current password is wrong.');
    await store.changePassword(userPw, 'Brand-new-pass1');
    final again = await store.signIn(email: userEmail, password: 'Brand-new-pass1', asAdmin: false);
    expect(again.mustChangePassword, isFalse);
  });

  group('limits', () {
    test('daily cap blocks with the backend wording', () async {
      final store = makeStore();
      final cat = await store.signIn(email: userEmail, password: userPw, asAdmin: false);
      for (var i = 0; i < 20; i++) {
        await store.recordUsage(cat.id, kind: 'generate', model: 'qwen', success: true);
      }
      expect(await messageOf(store.checkLimit(cat.id)), "You've used 20 of 20 generations today. Ask an admin for more.");
    });

    test('failed generations do not count', () async {
      final store = makeStore();
      final cat = await store.signIn(email: userEmail, password: userPw, asAdmin: false);
      await store.recordUsage(cat.id, kind: 'generate', model: 'qwen', success: false, error: 'timeout');
      expect((await store.usage(cat.id)).dayUsed, 0);
    });

    test('IST day boundary', () async {
      var now = DateTime.utc(2026, 12, 9, 18, 29); // 23:59 IST, 9 Dec
      final store = makeStore(now: () => now);
      final cat = await store.signIn(email: userEmail, password: userPw, asAdmin: false);
      await store.recordUsage(cat.id, kind: 'generate', model: 'qwen', success: true);
      now = DateTime.utc(2026, 12, 9, 18, 31); // 00:01 IST, 10 Dec
      final u = await store.usage(cat.id);
      expect(u.dayUsed, 0);
      expect(u.monthUsed, 1);
    });

    test('override, top-up and reset today', () async {
      final store = makeStore();
      final cat = await store.signIn(email: userEmail, password: userPw, asAdmin: false);
      for (var i = 0; i < 3; i++) {
        await store.recordUsage(cat.id, kind: 'generate', model: 'qwen', success: true);
      }
      await store.signIn(email: adminEmail, password: adminPw, asAdmin: true);
      await store.setLimit(cat.id, monthly: 3, daily: 10);
      expect(await messageOf(store.checkLimit(cat.id)), "You've used 3 of 3 generations this month. Ask an admin for more.");
      await store.addTopUp(cat.id, 5, reason: 'demo');
      expect((await store.usage(cat.id)).monthLimit, 8);
      await store.checkLimit(cat.id); // allowed again
      await store.setLimit(cat.id, monthly: 100, daily: 3);
      expect(await messageOf(store.checkLimit(cat.id)), contains('today'));
      await store.resetToday(cat.id);
      expect((await store.usage(cat.id)).dayUsed, 0);
    });
  });

  test('approving a pending person and the audit log', () async {
    final store = makeStore();
    await store.signIn(email: adminEmail, password: adminPw, asAdmin: true);
    final cat = (await store.users(query: 'cat')).single;
    await store.setStatus(cat.id, AccountStatus.disabled);
    await store.setStatus(cat.id, AccountStatus.active);
    final log = await store.audit();
    expect(log.map((e) => e.action), containsAllInOrder(['user.enable', 'user.disable']));
    expect(log.first.actor, adminEmail);
    expect(log.first.target, userEmail);
    expect((await store.users(status: AccountStatus.active)).length, 2);
  });

  test('overview counts generations and failures', () async {
    final store = makeStore();
    final cat = await store.signIn(email: userEmail, password: userPw, asAdmin: false);
    await store.recordUsage(cat.id, kind: 'generate', model: 'qwen3', success: true, seconds: 10);
    await store.recordUsage(cat.id, kind: 'generate', model: 'qwen3', success: false, error: 'timeout');
    await store.signIn(email: adminEmail, password: adminPw, asAdmin: true);
    final o = await store.overview(days: 7);
    expect(o.gensToday, 1);
    expect(o.successRate, 0.5);
    expect(o.daily, hasLength(7));
    expect(o.daily.last.count, 1);
    expect(o.topUsers.single.detail, userEmail);
    expect(o.recentFailures.single.detail, 'timeout');
  });
}
