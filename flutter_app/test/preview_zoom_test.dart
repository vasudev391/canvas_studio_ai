import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/theme/app_theme.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view/preview_canvas.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';

import 'widget_test.dart' show makeContainer;

// Zooming in must stay inside the canvas: no layout errors, and the panel
// beside it keeps getting its clicks.
void main() {
  for (final device in PreviewDevice.values) {
    testWidgets('zoom from 50% to 150% stays inside the canvas · ${device.name}', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = await makeContainer();
      addTearDown(container.dispose);
      final chat = await container.read(chatsViewModelProvider.notifier).create(prompt: 'Login', input: InputKind.prompt);
      container.read(chatsViewModelProvider.notifier).modify(
            chat.id,
            (c) => c.copyWith(revisions: [Revision(id: 'A', note: 'first', time: DateTime(2026, 12, 11), html: '<h1>Login</h1>')]),
          );
      container.read(previewSettingsProvider.notifier).setDevice(device);

      var panelTaps = 0;
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildStudioTheme(Brightness.dark),
          home: Scaffold(
            body: Column(children: [
              PreviewToolbar(chatId: chat.id),
              Expanded(
                child: Row(children: [
                  Expanded(child: PreviewCanvas(chatId: chat.id)),
                  SizedBox(width: 340, child: Center(child: TextButton(onPressed: () => panelTaps++, child: const Text('Panel button')))),
                ]),
              ),
            ]),
          ),
        ),
      ));
      await tester.pump();

      final settings = container.read(previewSettingsProvider.notifier);
      for (final z in [0.5, 0.8, 1.0, 1.2, 1.5]) {
        settings.setZoom(z);
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: 'zoom $z');
      }
      await tester.tap(find.text('Panel button'));
      expect(panelTaps, 1);
      expect(find.byTooltip('Zoom in'), findsOneWidget); // toolbar still there and reachable
    });
  }
}
