import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/app.dart';
import 'package:nj_ui_studio/core/config/dev_accounts.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/llm_probe.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';
import 'package:nj_ui_studio/data/sources/local_studio_data_source.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/services/llm_client.dart';

import 'widget_test.dart' show fakeModelServer, settle;

/// Signs in as the super admin, with one pending person waiting.
Future<(ProviderContainer, LocalAdminStore)> pumpAdmin(WidgetTester tester, {Size size = const Size(1440, 900)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final kv = MemoryStore();
  final store = LocalAdminStore(kv, seed: const DevAccounts(adminPassword: 'Test-Admin-Pass1!', userPassword: 'Test-User-Pass1!'));
  await store.ensureSeeded();
  // A pending sign-up (as the backend would create it).
  final users = await store.signIn(email: 'johndeo@gmail.com', password: 'Test-Admin-Pass1!', asAdmin: true).then((_) => store.users());
  await store.signOut();
  expect(users, hasLength(2));
  await kv.setString(LocalAdminStore.kUsers, (await kv.getString(LocalAdminStore.kUsers))!.replaceFirst(']', ',{"id":"p1","email":"meera@njgroup.in","name":"Meera Iyer","role":"user","status":"pending","reason":"Partner app","salt":"s","hash":"h"}]'));

  final client = fakeModelServer();
  final container = ProviderContainer(overrides: [
    dataSourceProvider.overrideWithValue(LocalStudioDataSource(llm: LlmClient(client), probe: LlmProbe(client), store: kv, accounts: store)),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const StudioApp()));
  await settle(tester);
  await container.read(sessionViewModelProvider.notifier).signIn(email: 'johndeo@gmail.com', password: 'Test-Admin-Pass1!', asAdmin: true);
  await settle(tester);
  return (container, store);
}

void main() {
  testWidgets('pending filter, then approve moves the person to active', (tester) async {
    final (container, store) = await pumpAdmin(tester);
    container.read(routerProvider).go(Routes.adminUsers);
    await settle(tester);
    expect(find.text('People and access'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Pending 1'));
    await settle(tester);
    expect(find.text('Meera Iyer'), findsOneWidget);
    expect(find.text('Cat Deo'), findsNothing);

    await tester.tap(find.text('Approve'));
    await settle(tester);
    expect(find.text('Meera Iyer'), findsNothing); // no longer pending
    final meera = (await store.users(query: 'meera')).single;
    expect(meera.profile.status, AccountStatus.active);
    expect((await store.audit()).first.action, 'user.approve');
  });

  testWidgets('user detail: disable asks first, then shows Disabled', (tester) async {
    final (container, store) = await pumpAdmin(tester);
    final cat = (await store.users(query: 'cat')).single;
    container.read(routerProvider).go(Routes.adminUser(cat.id));
    await settle(tester);
    expect(find.text('Cat Deo'), findsWidgets);

    await tester.tap(find.text('Disable account'));
    await settle(tester);
    expect(find.text('Disable Cat Deo?'), findsOneWidget);
    await tester.tap(find.text('Disable'));
    await settle(tester);
    expect(find.text('DISABLED'), findsOneWidget);
    expect(find.text('Enable account'), findsOneWidget);
  });

  testWidgets('top-up raises the monthly limit on the detail page', (tester) async {
    final (container, store) = await pumpAdmin(tester);
    final cat = (await store.users(query: 'cat')).single;
    container.read(routerProvider).go(Routes.adminUser(cat.id));
    await settle(tester);
    expect(find.text('0 / 100'), findsOneWidget);
    await tester.tap(find.text('+ 20 generations'));
    await settle(tester);
    expect(find.text('0 / 120'), findsOneWidget);
  });

  testWidgets('admin pages work at phone width', (tester) async {
    final (container, _) = await pumpAdmin(tester, size: const Size(390, 844));
    container.read(routerProvider).go(Routes.adminUsers);
    await settle(tester);
    expect(find.text('People and access'), findsOneWidget);
    expect(tester.takeException(), isNull); // no overflow
  });
}
