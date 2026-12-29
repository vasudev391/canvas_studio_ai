import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/storage/tab_storage.dart';
import 'package:nj_ui_studio/features/settings/view_model/settings_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';

import 'hardening_test.dart' show Server, online, settle, show;
import 'screens_test.dart' show Studio;

void main() {
  test('closing the tab is held up only while the AI works', () async {
    final s = Server()..holdBuild = Completer();
    final c = await online(s);
    final guard = c.read(leaveGuardProvider);
    expect(guard.busy, isFalse);
    final done = c.read(workspaceViewModelProvider('c0').notifier).send('Make it green');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(guard.busy, isTrue);
    s.holdBuild!.complete();
    await done;
    expect(guard.busy, isFalse);
  });

  test('the theme and other choices are there after a refresh', () {
    final kept = MemoryTabStorage();
    ProviderContainer open() {
      final c = ProviderContainer(overrides: [deviceStorageProvider.overrideWithValue(kept)]);
      addTearDown(c.dispose);
      return c;
    }

    final c = open();
    expect(c.read(settingsViewModelProvider).themeMode, ThemeMode.dark);
    c.read(settingsViewModelProvider.notifier)
      ..setTheme(ThemeMode.light)
      ..setCompact(true);
    final again = open().read(settingsViewModelProvider);
    expect((again.themeMode, again.compact, again.askBeforeNewWidget), (ThemeMode.light, true, true));
    kept.write('nj.settings', 'broken');
    expect(open().read(settingsViewModelProvider).themeMode, ThemeMode.dark);
  });

  for (final (where, saved) in [('a conversation', <Map<String, dynamic>>[]), ('a chat with a screen', [Server.rev('A', '<p>A</p>')])]) {
    testWidgets('a long chat has a way back to the latest message in $where', (tester) async {
      final talk = [
        for (var i = 0; i < 30; i++) ...[
          {'id': 'u$i', 'sender': 'user', 'text': 'Question $i'},
          {'id': 'a$i', 'sender': 'ai', 'text': 'Answer $i\n\nwith a second line', if (saved.isNotEmpty && i == 29) 'revision': 'A'},
        ],
      ];
      await show(tester, Studio(talk, saved: saved), Routes.chat('c0'));
      await settle(tester);
      expect(find.byTooltip('Jump to latest'), findsNothing);
      expect(find.textContaining('Answer 29', findRichText: true), findsWidgets);
      final list = find.ancestor(of: find.text('Question 29'), matching: find.byType(Scrollable)).first;
      await tester.drag(list, const Offset(0, 1500));
      await settle(tester);
      expect(find.byTooltip('Jump to latest'), findsOneWidget);
      await tester.tap(find.byTooltip('Jump to latest'));
      await settle(tester);
      expect(find.text('Question 29'), findsOneWidget);
      expect(find.byTooltip('Jump to latest'), findsNothing);
    });
  }
}
