import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/app.dart';
import 'package:nj_ui_studio/core/config/dev_accounts.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/llm_probe.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';
import 'package:nj_ui_studio/data/sources/local_studio_data_source.dart';
import 'package:nj_ui_studio/services/llm_client.dart';

import 'widget_test.dart' show fakeModelServer, settle;

const accounts = DevAccounts(adminPassword: 'Test-Admin-Pass1!', userPassword: 'Test-User-Pass1!');

Future<ProviderContainer> pumpApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final kv = MemoryStore();
  final client = fakeModelServer();
  final container = ProviderContainer(overrides: [
    dataSourceProvider.overrideWithValue(
      LocalStudioDataSource(llm: LlmClient(client), probe: LlmProbe(client), store: kv, accounts: LocalAdminStore(kv, seed: accounts)),
    ),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const StudioApp()));
  await settle(tester);
  return container;
}

Future<void> signIn(WidgetTester tester, {required String email, required String password, bool admin = false}) async {
  if (admin) {
    await tester.tap(find.text('Admin login'));
    await settle(tester);
  }
  await tester.enterText(find.widgetWithText(TextField, 'Work email'), email);
  await tester.enterText(find.widgetWithText(TextField, 'Password'), password);
  await tester.tap(find.text(admin ? 'Sign in to admin panel' : 'Sign in'));
  await settle(tester);
}

void main() {
  testWidgets('user login opens the studio', (tester) async {
    await pumpApp(tester);
    expect(find.text('User login'), findsOneWidget);
    expect(find.text('Admin login'), findsOneWidget);
    await signIn(tester, email: 'catdeo@gmail.com', password: 'Test-User-Pass1!');
    expect(find.text('What screen do you need?'), findsOneWidget);
    expect(find.textContaining('Change your password'), findsOneWidget); // first sign-in banner
  });

  for (final size in const [Size(1440, 900), Size(1920, 1080), Size(1000, 480), Size(390, 800)]) {
    testWidgets('new chat keeps the chat box at the bottom, ${size.width.toInt()} x ${size.height.toInt()}', (tester) async {
      await pumpApp(tester);
      await signIn(tester, email: 'catdeo@gmail.com', password: 'Test-User-Pass1!');
      tester.view.physicalSize = size;
      await settle(tester);

      expect(find.text('START FROM AN EXAMPLE'), findsNothing);
      expect(find.text('Login with OTP'), findsNothing);
      expect(find.text('Reference projects'), findsNothing);

      final send = find.text('Generate UI');
      await tester.ensureVisible(send); // a short window scrolls
      await settle(tester);
      final tabs = find.byType(NavigationBar); // phones only
      final floor = tabs.evaluate().isEmpty ? size.height : tester.getRect(tabs).top;
      expect(tester.getRect(send).bottom, inInclusiveRange(floor - 60, floor));
      if (size.height >= 900) {
        final gap = tester.getRect(find.byIcon(Icons.edit_note)).top - tester.getRect(find.text('What screen do you need?')).bottom;
        expect(gap, greaterThan(150));
      }
    });
  }

  testWidgets('admin tab refuses a user account', (tester) async {
    await pumpApp(tester);
    await signIn(tester, email: 'catdeo@gmail.com', password: 'Test-User-Pass1!', admin: true);
    expect(find.text("This account isn't an admin."), findsOneWidget);
  });

  testWidgets('admin login opens the admin panel', (tester) async {
    await pumpApp(tester);
    await signIn(tester, email: 'johndeo@gmail.com', password: 'Test-Admin-Pass1!', admin: true);
    expect(find.text('How the studio is being used'), findsOneWidget);
    expect(find.text('DEMO · this browser only'), findsOneWidget);
  });

  testWidgets('a user cannot open admin pages', (tester) async {
    final container = await pumpApp(tester);
    await signIn(tester, email: 'catdeo@gmail.com', password: 'Test-User-Pass1!');
    container.read(routerProvider).go(Routes.adminUsers);
    await settle(tester);
    expect(find.text('People and access'), findsNothing);
    expect(find.text('What screen do you need?'), findsOneWidget);
  });

  testWidgets('wrong password shows the message', (tester) async {
    await pumpApp(tester);
    await signIn(tester, email: 'catdeo@gmail.com', password: 'Nope-nope-1!');
    expect(find.text('Wrong email or password.'), findsOneWidget);
  });
}
