import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/app.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/data/sources/mock_studio_data_source.dart';
import 'package:nj_ui_studio/features/ai_model/view_model/ai_model_view_model.dart';
import 'package:nj_ui_studio/features/chat/view_model/chats_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';

/// Dependency injection in tests: swap the data source for a fast mock.
ProviderContainer makeContainer() => ProviderContainer(overrides: [
      dataSourceProvider.overrideWithValue(MockStudioDataSource(delay: Duration.zero)),
    ]);

void main() {
  test('sending a prompt streams steps and adds a new revision', () async {
    final container = makeContainer();
    addTearDown(container.dispose);

    final chats = await container.read(chatsViewModelProvider.future);
    final chat = chats.first;
    final before = chat.revisions.length;

    await container.read(workspaceViewModelProvider(chat.id).notifier).send('Make the summary a card');

    final after = container.read(chatByIdProvider(chat.id))!;
    expect(after.revisions.length, before + 1);
    expect(after.messages.last.sender, Sender.ai);
    expect(after.messages.last.pending, isFalse);
    expect(after.messages.last.steps.every((s) => s.done), isTrue);
    expect(container.read(workspaceViewModelProvider(chat.id)).generating, isFalse);
  });

  test('restore adds a new revision instead of overwriting', () async {
    final container = makeContainer();
    addTearDown(container.dispose);
    final chat = (await container.read(chatsViewModelProvider.future)).first;
    final first = chat.revisions.first.id;

    await container.read(workspaceViewModelProvider(chat.id).notifier).restore(first);

    final after = container.read(chatByIdProvider(chat.id))!;
    expect(after.revisions.length, chat.revisions.length + 1);
    expect(after.revisions.last.note, 'Restored REV $first');
  });

  test('a custom on-prem provider can be added, made active, and keeps its key secret', () async {
    final container = makeContainer();
    addTearDown(container.dispose);
    await container.read(aiModelsViewModelProvider.future);

    final editor = container.read(llmEditorViewModelProvider('new').notifier);
    final sub = container.listen(llmEditorViewModelProvider('new'), (_, __) {});
    addTearDown(sub.close);

    // Blank form is refused with field errors.
    editor.setKind(LlmKind.openAiCompatible);
    expect(await editor.save(), isFalse);
    expect(container.read(llmEditorViewModelProvider('new')).errors.keys, containsAll(['baseUrl', 'model']));

    editor.edit((p) => p.copyWith(
          name: 'Gateway',
          baseUrl: 'http://10.1.2.3:9000/v1',
          model: 'qwen3.8-27b',
          apiKey: 'secret',
          authHeader: 'X-API-Key',
          authPrefix: '',
          extraHeaders: {'X-Team': 'canvas'},
        ));
    expect(await editor.save(makeActive: true), isTrue);

    final active = container.read(activeLlmProvider)!;
    expect(active.name, 'Gateway');
    expect(active.authHeader, 'X-API-Key');
    expect(active.hasApiKey, isTrue);
    expect(active.apiKey, isNull); // never comes back
  });

  testWidgets('signed-out users land on the login page, then reach the app', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(ProviderScope(
      overrides: [dataSourceProvider.overrideWithValue(MockStudioDataSource(delay: Duration.zero))],
      child: const StudioApp(),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Continue with NJGroup SSO'), findsOneWidget);

    await tester.tap(find.text('Continue with NJGroup SSO'));
    await tester.pumpAndSettle();
    expect(find.text('What screen do you need?'), findsOneWidget);
  });
}
