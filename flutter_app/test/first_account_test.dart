import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/config/dev_accounts.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';

// The hosted test build has no built-in password: with FIRST_ACCOUNT_ADMIN,
// the first account made in a browser is its admin.

const pw = 'First-Admin-Pass1!';

void main() {
  test('the first account in this browser is an active super admin, the next one waits', () async {
    final store = LocalAdminStore(MemoryStore(), seed: const DevAccounts(firstAccountAdmin: true));
    await store.signUp(name: 'Vasu', email: 'Vasu@Example.com', password: pw);
    final admin = await store.signIn(email: 'vasu@example.com', password: pw, asAdmin: true);
    expect(admin.role, Role.superAdmin);
    expect(admin.mustChangePassword, isFalse);

    await store.signUp(name: 'Next', email: 'next@example.com', password: pw);
    await expectLater(store.signIn(email: 'next@example.com', password: pw, asAdmin: false), throwsA(anything));
  });

  test('without the setting, a first sign-up still waits for an admin', () async {
    final store = LocalAdminStore(MemoryStore(), seed: const DevAccounts());
    await store.signUp(name: 'Vasu', email: 'vasu@example.com', password: pw);
    await expectLater(store.signIn(email: 'vasu@example.com', password: pw, asAdmin: false), throwsA(anything));
  });

  test('the default accounts still come first when their passwords are given', () async {
    final store = LocalAdminStore(MemoryStore(), seed: const DevAccounts(adminPassword: pw, firstAccountAdmin: true));
    await store.signUp(name: 'Someone', email: 'someone@example.com', password: pw);
    await expectLater(store.signIn(email: 'someone@example.com', password: pw, asAdmin: false), throwsA(anything));
  });
}
