import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/router/app_router.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/storage/tab_storage.dart';
import 'package:nj_ui_studio/features/settings/view_model/settings_view_model.dart';
import 'package:nj_ui_studio/features/shell/view/sidebar.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';

import 'hardening_test.dart' show Server, settle, show;
import 'login_admin_test.dart' show pumpApp;
import 'model_keys_test.dart' show text;
import 'outside_models_test.dart' show field;

Future<void> drag(WidgetTester tester, Key handle, Offset by) async {
  final g = await tester.startGesture(tester.getCenter(find.byKey(handle)), kind: PointerDeviceKind.mouse);
  for (var i = 0; i < 10; i++) {
    await g.moveBy(by / 10);
    await tester.pump();
  }
  await g.up();
  await settle(tester);
}

const right = Key('size-width'), bottom = Key('size-height'), corner = Key('size-both');

void main() {
  group('the sign-in page', () {
    testWidgets('is empty after changing between User and Admin, both ways', (tester) async {
      await pumpApp(tester);
      for (final next in ['Admin login', 'User login']) {
        await tester.enterText(field('Work email'), 'someone@example.com');
        await tester.enterText(field('Password'), 'Secret-1!');
        await tester.tap(find.byTooltip('Show password'));
        await tester.pump();
        await tester.tap(find.text(next));
        await settle(tester);
        expect((text(tester, 'Work email'), text(tester, 'Password')), ('', ''));
        expect(find.byTooltip('Show password'), findsOneWidget); // hidden again
      }
    });

    testWidgets('the old error goes too, and the same tab changes nothing', (tester) async {
      await pumpApp(tester);
      await tester.enterText(field('Work email'), 'someone@example.com');
      await tester.tap(find.text('Sign in'));
      await settle(tester);
      expect(find.text('Enter your email and password.'), findsOneWidget);
      await tester.tap(find.text('User login'));
      await settle(tester);
      expect(text(tester, 'Work email'), 'someone@example.com');
      await tester.tap(find.text('Admin login'));
      await settle(tester);
      expect(find.text('Enter your email and password.'), findsNothing);
    });
  });

  group('the preview', () {
    const window = Size(1700, 1100);
    Size size(ProviderContainer c) => c.read(previewSettingsProvider).size;

    testWidgets('gets wider and higher by dragging its edges', (tester) async {
      final c = await show(tester, Server(), Routes.chat('c0'), size: window);
      expect(size(c), const Size(360, 760));
      await drag(tester, right, const Offset(50, 0));
      expect(size(c).width, closeTo(460, 2)); // it is centred: both sides move
      expect(size(c).height, 760);
      expect(find.text('${size(c).width.round()} px'), findsOneWidget);
      await drag(tester, bottom, const Offset(0, -50));
      expect(size(c).height, closeTo(660, 2));
      await drag(tester, corner, const Offset(-20, -20));
      expect(size(c).width, closeTo(420, 3));
      expect(size(c).height, closeTo(620, 3));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the edge stays under the cursor', (tester) async {
      await show(tester, Server(), Routes.chat('c0'), size: window);
      final before = tester.getCenter(find.byKey(right)).dx;
      await drag(tester, right, const Offset(60, 0));
      expect(tester.getCenter(find.byKey(right)).dx, closeTo(before + 60, 2));
    });

    testWidgets('each device has its own size, and a double-click brings the normal one back', (tester) async {
      final c = await show(tester, Server(), Routes.chat('c0'), size: window);
      final vm = c.read(previewSettingsProvider.notifier);
      await drag(tester, right, const Offset(50, 0));
      vm.setDevice(PreviewDevice.tablet);
      await settle(tester);
      expect(size(c), const Size(800, 600));
      await drag(tester, bottom, const Offset(0, -40));
      expect(size(c).height, closeTo(520, 2));
      vm.setDevice(PreviewDevice.mobile);
      await settle(tester);
      expect(size(c).width, closeTo(460, 2));
      await tester.tap(find.byKey(right), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(find.byKey(right), kind: PointerDeviceKind.mouse);
      await settle(tester);
      expect(size(c), const Size(360, 760));
      vm.setDevice(PreviewDevice.tablet);
      expect(size(c).height, closeTo(520, 2)); // only the one on screen
    });

    test('never gets too small or too big', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final vm = c.read(previewSettingsProvider.notifier);
      vm.setSize(const Size(5, 5));
      expect(c.read(previewSettingsProvider).size, const Size(240, 320));
      vm.setSize(const Size(9000, 9000));
      expect(c.read(previewSettingsProvider).size, const Size(2560, 2560));
    });

    testWidgets('the full screen has the same size', (tester) async {
      final c = await show(tester, Server(), Routes.chat('c0'), size: window);
      c.read(previewSettingsProvider.notifier).setSize(const Size(500, 700));
      c.read(routerProvider).go(Routes.preview('c0'));
      await settle(tester);
      expect(find.byWidgetPredicate((w) => w is AnimatedContainer && w.constraints == BoxConstraints.tight(const Size(500, 700))), findsOneWidget);
    });
  });

  group('the menus on the left', () {
    testWidgets('the chat list hides and comes back; the icons stay', (tester) async {
      final c = await show(tester, Server(), Routes.chat('c0'));
      expect(find.byType(Sidebar), findsOneWidget);
      await tester.tap(find.byTooltip('Hide the chat list'));
      await settle(tester);
      expect(find.byType(Sidebar), findsNothing);
      expect(find.byTooltip('Projects'), findsOneWidget);
      c.read(routerProvider).go(Routes.newChat);
      await settle(tester);
      expect(find.byType(Sidebar), findsNothing); // on the next page too
      await tester.tap(find.byTooltip('Show the chat list'));
      await settle(tester);
      expect(find.byType(Sidebar), findsOneWidget);
    });

    testWidgets('no button where there is no chat list', (tester) async {
      await show(tester, Server(), Routes.settings);
      expect(find.byTooltip('Hide the chat list'), findsNothing);
    });

    testWidgets('the admin menu becomes icons that still work', (tester) async {
      final c = await show(tester, Server(), Routes.admin, who: 'boss');
      expect(find.text('Audit log'), findsOneWidget);
      await tester.tap(find.byTooltip('Make the menu small'));
      await settle(tester);
      expect(find.text('Audit log'), findsNothing);
      await tester.tap(find.byTooltip('Audit log'));
      await settle(tester);
      expect(c.read(routerProvider).routerDelegate.currentConfiguration.uri.path, Routes.adminAudit);
      await tester.tap(find.byTooltip('Make the menu big'));
      await settle(tester);
      expect(find.text('Usage & limits'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('the choice is there after a refresh', () {
      final kept = MemoryTabStorage();
      SettingsState open([void Function(SettingsViewModel)? change]) {
        final c = ProviderContainer(overrides: [deviceStorageProvider.overrideWithValue(kept)]);
        addTearDown(c.dispose);
        change?.call(c.read(settingsViewModelProvider.notifier));
        return c.read(settingsViewModelProvider);
      }

      expect((open().chatListOpen, open().adminMenuOpen), (true, true));
      open((vm) => vm
        ..toggleChatList()
        ..toggleAdminMenu());
      expect((open().chatListOpen, open().adminMenuOpen), (false, false));
    });
  });
}
