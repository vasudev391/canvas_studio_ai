import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/app.dart';
import 'package:nj_ui_studio/core/config/dev_accounts.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/llm_probe.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';
import 'package:nj_ui_studio/data/sources/local_studio_data_source.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/services/llm_client.dart';

import 'widget_test.dart' show fakeModelServer, settle;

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

  test('the sign-in page offers the admin account only while this browser has none', () async {
    final store = LocalAdminStore(MemoryStore(), seed: const DevAccounts(firstAccountAdmin: true));
    expect(await store.firstAccountFree(), isTrue);
    await store.signUp(name: 'Vasu', email: 'vasu@example.com', password: pw);
    expect(await store.firstAccountFree(), isFalse);
    expect(await LocalAdminStore(MemoryStore(), seed: const DevAccounts()).firstAccountFree(), isFalse);
  });

  testWidgets('a fresh browser is asked to create the admin account, and is then signed in', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final kv = MemoryStore();
    final client = fakeModelServer();
    final container = ProviderContainer(overrides: [
      dataSourceProvider.overrideWithValue(LocalStudioDataSource(
          llm: LlmClient(client), probe: LlmProbe(client), store: kv, accounts: LocalAdminStore(kv, seed: const DevAccounts(firstAccountAdmin: true)))),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const StudioApp()));
    await settle(tester);

    expect(find.text('Welcome to NJ Canvas AI'), findsOneWidget);
    await tester.tap(find.text('Create the admin account'));
    await settle(tester);
    expect(find.text('Create the admin account'), findsOneWidget); // the sign-up page's title
    for (final (label, value) in [('Name', 'Vasu'), ('Work email', 'vasu@example.com'), ('Password', pw), ('Password again', pw)]) {
      await tester.enterText(find.widgetWithText(TextField, label), value);
    }
    await tester.tap(find.text('Create account'));
    await settle(tester);

    final session = container.read(sessionViewModelProvider);
    expect(session.signedIn, isTrue);
    expect(session.user!.role, Role.superAdmin);
  });
}
