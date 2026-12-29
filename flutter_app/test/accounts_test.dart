import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/network/api_client.dart';
import 'package:nj_ui_studio/core/network/token_store.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/http_admin_data_source.dart';
import 'package:nj_ui_studio/data/sources/http_studio_data_source.dart';
import 'package:nj_ui_studio/data/sources/key_value_store.dart';
import 'package:nj_ui_studio/data/sources/llm_probe.dart';
import 'package:nj_ui_studio/data/sources/local_admin_store.dart';
import 'package:nj_ui_studio/data/sources/local_studio_data_source.dart';
import 'package:nj_ui_studio/features/auth/view_model/session_view_model.dart';
import 'package:nj_ui_studio/services/llm_client.dart';

import 'admin_views_test.dart' show pumpAdmin;
import 'http_admin_test.dart' show config, json;
import 'login_admin_test.dart' show accounts, pumpApp, signIn;
import 'widget_test.dart' show settle;

Matcher refused(String message) => throwsA(isA<ApiException>().having((e) => e.message, 'message', message));

Future<void> fill(WidgetTester tester, Map<String, String> fields) async {
  for (final e in fields.entries) {
    await tester.enterText(find.widgetWithText(TextField, e.key), e.value);
  }
  await tester.pump();
}

void main() {
  group('an admin adds a user', () {
    Future<LocalAdminStore> open(WidgetTester tester, {Size size = const Size(1440, 900)}) async {
      final (container, store) = await pumpAdmin(tester, size: size);
      container.read(routerProvider).go(Routes.adminUsers);
      await settle(tester);
      await tester.tap(find.text('Add user'));
      await settle(tester);
      return store;
    }

    testWidgets('with a password, and the person can sign in', (tester) async {
      final store = await open(tester);
      await fill(tester, {'Name': 'Asha Rao', 'Work email': 'Asha@NJGroup.in', 'First password (optional)': 'First-pass-1'});
      await tester.tap(find.text('Add'));
      await settle(tester);
      expect(find.text('Asha Rao'), findsOneWidget); // in the list
      await store.signOut();
      final asha = await store.signIn(email: 'asha@njgroup.in', password: 'First-pass-1', asAdmin: false);
      expect((asha.role, asha.mustChangePassword), (Role.user, true));
    });

    testWidgets('without a password one is made and shown', (tester) async {
      final store = await open(tester, size: const Size(390, 800));
      await fill(tester, {'Name': 'Asha Rao', 'Work email': 'asha@njgroup.in'});
      await tester.tap(find.text('Add'));
      await settle(tester);
      final shown = tester.widget<SelectableText>(find.descendant(of: find.byType(AlertDialog), matching: find.byType(SelectableText))).data!;
      await store.signOut();
      expect((await store.signIn(email: 'asha@njgroup.in', password: shown, asAdmin: false)).name, 'Asha Rao');
    });

    testWidgets('a problem is shown and nothing typed is lost', (tester) async {
      await open(tester);
      await fill(tester, {'Name': 'Cat Again', 'Work email': 'catdeo@gmail.com'});
      await tester.tap(find.text('Add'));
      await settle(tester);
      expect(find.text('An account with this email already exists.'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Cat Again'), findsOneWidget);
    });

    test('only a super admin can add an admin', () async {
      final store = LocalAdminStore(MemoryStore(), seed: accounts);
      await store.signIn(email: 'johndeo@gmail.com', password: 'Test-Admin-Pass1!', asAdmin: true);
      await store.addUser(name: 'Second', email: 'second@njgroup.in', role: Role.admin, password: 'First-pass-1');
      await store.signIn(email: 'second@njgroup.in', password: 'First-pass-1', asAdmin: true);
      await expectLater(store.addUser(name: 'Third', email: 'third@njgroup.in', role: Role.admin), refused('Only a super admin can add an admin.'));
    });

    test('the server gets the details and its password comes back', () async {
      late http.Request sent;
      final api = ApiClient(
        client: MockClient((r) async {
          sent = r;
          return json({'user': {'id': 'u9'}, 'temp_password': 'Nj-made-42'}, 201);
        }),
        config: config,
        tokens: TokenStore()..token = 't',
      );
      expect(await HttpAdminDataSource(api).addUser(name: 'Asha', email: 'a@b.in', department: 'IT', role: Role.admin), 'Nj-made-42');
      expect('${sent.method} ${sent.url.path}', 'POST /api/admin/users');
      expect(jsonDecode(sent.body), {'name': 'Asha', 'email': 'a@b.in', 'department': 'IT', 'role': 'admin', 'password': ''});
    });
  });

  group('a person creates an account', () {
    const form = {'Name': 'Meera Iyer', 'Work email': 'meera@njgroup.in', 'Password': 'Signup-pass-1', 'Password again': 'Signup-pass-1'};

    testWidgets('from the sign-in page, and waits for an admin', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Create an account'));
      await settle(tester);
      await fill(tester, form);
      await tester.tap(find.text('Create account'));
      await settle(tester);
      expect(find.textContaining('waiting for an admin'), findsOneWidget);

      await tester.tap(find.text('Back to sign in'));
      await settle(tester);
      await signIn(tester, email: 'meera@njgroup.in', password: 'Signup-pass-1');
      expect(find.text('Your account is waiting for admin approval.'), findsOneWidget);
    });

    testWidgets('different passwords are noticed', (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Create an account'));
      await settle(tester);
      await fill(tester, {...form, 'Password again': 'Other-pass-1'});
      await tester.tap(find.text('Create account'));
      await settle(tester);
      expect(find.text("The passwords don't match."), findsOneWidget);
    });

    testWidgets('also after somebody signed out in this tab', (tester) async {
      final container = await pumpApp(tester);
      await signIn(tester, email: 'catdeo@gmail.com', password: 'Test-User-Pass1!');
      await container.read(sessionViewModelProvider.notifier).signOut();
      await settle(tester);
      await tester.tap(find.text('Create an account'));
      await settle(tester);
      expect(find.text('Create account'), findsOneWidget);
    });

    testWidgets('but the button is gone when an admin turned it off', (tester) async {
      final container = await pumpApp(tester);
      await signIn(tester, email: 'johndeo@gmail.com', password: 'Test-Admin-Pass1!', admin: true);
      final admin = container.read(adminDataSourceProvider);
      await admin.saveSettings((await admin.settings()).copyWith(signupOpen: false));
      await container.read(sessionViewModelProvider.notifier).signOut();
      await settle(tester);
      expect(find.text('Sign in'), findsOneWidget);
      expect(find.text('Create an account'), findsNothing);
    });

    test('the server says if it is on', () async {
      Future<bool> ask(http.Response r) {
        final tokens = TokenStore();
        return HttpStudioDataSource(ApiClient(client: MockClient((q) async => q.url.path == '/api/auth/options' ? r : fail('wrong path')), config: config, tokens: tokens), tokens).signupOpen();
      }

      expect(await ask(json({'signup_open': false})), isFalse);
      expect(await ask(json({'signup_open': true})), isTrue);
    });

    test('but not when an admin closed it, or from another email domain', () async {
      final store = LocalAdminStore(MemoryStore(), seed: accounts);
      await store.signIn(email: 'johndeo@gmail.com', password: 'Test-Admin-Pass1!', asAdmin: true);
      Future<void> ask() => store.signUp(name: 'Meera', email: 'meera@gmail.com', password: 'Signup-pass-1');
      await store.saveSettings((await store.settings()).copyWith(allowedDomains: ['njgroup.in']));
      await expectLater(ask(), refused('Use your work email (njgroup.in).'));
      await store.saveSettings((await store.settings()).copyWith(signupOpen: false));
      await expectLater(ask(), refused('Sign-up is closed. Ask an admin for an account.'));
    });

    test('the server gets the form without a sign-in', () async {
      late http.Request sent;
      final tokens = TokenStore();
      final api = ApiClient(
        client: MockClient((r) async {
          sent = r;
          return json({'detail': 'Thanks.'}, 202);
        }),
        config: config,
        tokens: tokens,
      );
      await HttpStudioDataSource(api, tokens).signUp(name: 'Meera', email: 'm@b.in', password: 'Signup-pass-1', department: 'IT', reason: 'Team');
      expect('${sent.method} ${sent.url.path}', 'POST /api/auth/signup');
      expect(jsonDecode(sent.body), {'name': 'Meera', 'email': 'm@b.in', 'password': 'Signup-pass-1', 'department': 'IT', 'reason': 'Team'});
    });
  });

  group('without a server, outside AI addresses', () {
    final outside = LlmProvider.blank(LlmKind.vllm).copyWith(name: 'Cloud', baseUrl: 'https://api.openai.com/v1', model: 'm');
    final client = MockClient((_) async => fail('the outside address was called'));

    test('cannot be saved, by an admin either', () async {
      final kv = MemoryStore();
      final store = LocalAdminStore(kv, seed: accounts);
      final data = LocalStudioDataSource(llm: LlmClient(client), probe: LlmProbe(client), store: kv, accounts: store);
      await store.signIn(email: 'johndeo@gmail.com', password: 'Test-Admin-Pass1!', asAdmin: true);
      await expectLater(data.saveLlmProvider(outside), refused(outsideAddress));
    });

    test('are never called', () async {
      expect((await LlmProbe(client).test(outside)).message, outsideAddress);
      await expectLater(LlmClient(client).complete(provider: outside, messages: const [], temperature: 0), refused(outsideAddress));
    });

    test('a server name on the company network is fine', () => expect(looksSelfHosted('http://qwen:8000/v1'), isTrue));
  });
}
