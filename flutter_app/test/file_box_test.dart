import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/features/projects/view_model/projects_view_model.dart';
import 'package:nj_ui_studio/features/welcome/view_model/welcome_view_model.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';
import 'package:nj_ui_studio/services/file_drop.dart';
import 'package:nj_ui_studio/services/project_folder.dart';
import 'package:nj_ui_studio/services/project_zip.dart';

import 'hardening_test.dart' show Server, chatOf, online, settle, show;
import 'project_reference_test.dart' show colours;
import 'retry_drop_logout_test.dart' show dropped;

Uint8List zip(Map<String, String> files) {
  final a = Archive();
  files.forEach((name, text) => a.addFile(ArchiveFile(name, utf8.encode(text).length, utf8.encode(text))));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

final app = zip({'shop-main/pubspec.yaml': 'name: shop', 'shop-main/lib/c.dart': colours, 'shop-main/README.md': 'hi', 'shop-main/build/x.dart': 'class No {}'});
DroppedFile file(String name, Uint8List bytes, {int? size}) => DroppedFile(name: name, size: size ?? bytes.length, read: () async => bytes);

/// Accepts new projects and a chat's reference.
Server withProjects(List<String> references) => Server()
  ..first = (r) async {
    if (r.url.path == '/api/projects' && r.method == 'POST') {
      final name = (jsonDecode(r.body) as Map)['name'];
      return (200, {'id': 'z1', 'name': name, 'widget_count': 0, 'status': 'analysed', 'progress': 1});
    }
    if (r.url.path.endsWith('/reference')) {
      references.add('${(jsonDecode(r.body) as Map)['project_id']}');
      return (200, {'project_id': references.last});
    }
    return null;
  };

void main() {
  group('Files show at once', () {
    for (final (where, route) in [('a new chat', Routes.newChat), ('a chat with a screen', Routes.chat('c0'))]) {
      testWidgets('with a circular progress in $where, and Send waits', (tester) async {
        final s = Server();
        final c = await show(tester, s, route);
        final slow = Completer<Uint8List>();
        c.read(fileDropsProvider).drop([dropped('a.txt', 'one'), DroppedFile(name: 'b.txt', size: 3, read: () => slow.future)]);
        await settle(tester);
        final newChat = route == Routes.newChat;
        List<(String, bool)> files() => [for (final a in newChat ? c.read(welcomeViewModelProvider).attachments : c.read(workspaceViewModelProvider('c0')).attachments) (a.name, a.loading)];
        expect(files(), [('a.txt', false), ('b.txt', true)]);
        expect(find.byKey(const ValueKey('loading b.txt')), findsOneWidget);
        await tester.enterText(find.byType(TextField).last, 'Plan these');
        await tester.pump();
        newChat ? expect(await tester.runAsync(() => c.read(welcomeViewModelProvider.notifier).start('Plan these')), isNull) : expect(await tester.runAsync(() => c.read(workspaceViewModelProvider('c0').notifier).send('Plan these')), isFalse);
        expect(chatOf(c).messages, hasLength(2));
        slow.complete(Uint8List.fromList(utf8.encode('two')));
        await settle(tester);
        expect(files(), [('a.txt', false), ('b.txt', false)]);
        expect(find.byKey(const ValueKey('loading b.txt')), findsNothing);
      });
    }

    test('one removed while it is read stays away', () async {
      final c = await online(Server());
      final slow = Completer<Uint8List>();
      final vm = c.read(workspaceViewModelProvider('c0').notifier);
      final done = vm.attach([DroppedFile(name: 'b.txt', size: 3, read: () => slow.future)]);
      vm.removeAttachment(c.read(workspaceViewModelProvider('c0')).attachments.single.id);
      slow.complete(Uint8List(3));
      expect(await done, isEmpty);
      expect(c.read(workspaceViewModelProvider('c0')).attachments, isEmpty);
    });

    test('a huge file is not read', () async {
      var read = false;
      final c = await online(Server());
      final vm = c.read(workspaceViewModelProvider('c0').notifier);
      await vm.attach([
        DroppedFile(name: 'big.pdf', size: 26 * 1024 * 1024, read: () async {
          read = true;
          return Uint8List(0);
        }),
      ]);
      final a = c.read(workspaceViewModelProvider('c0')).attachments.single;
      expect((read, a.bytes, a.loading), (false, null, false));
      expect(a.note, contains('Too large'));
    });
  });

  group('A zip with a Flutter project', () {
    test('is read like a folder, only the files that matter', () {
      final f = readProjectZip('shop-main.zip', app);
      expect(f.name, 'shop-main');
      expect([for (final x in f.files) x.path], ['pubspec.yaml', 'lib/c.dart']);
    });

    test('with other code, or damaged, says so', () {
      expect(() => readProjectZip('site.zip', zip({'index.js': 'x'})), throwsA(isA<FolderException>().having((e) => e.message, 'message', contains('No Flutter code'))));
      expect(() => readProjectZip('bad.zip', Uint8List.fromList([1, 2, 3])), throwsA(isA<FolderException>().having((e) => e.message, 'message', contains('bad.zip'))));
    });

    test('becomes the reference of the chat it was dropped in, not an attachment', () async {
      final refs = <String>[];
      final c = await online(withProjects(refs));
      final said = await c.read(workspaceViewModelProvider('c0').notifier).attach([file('shop-main.zip', app), dropped('srs.txt', 'x')]);
      expect(said.single, allOf(contains('shop'), contains('follows')));
      expect(refs, ['z1']);
      expect(chatOf(c).projectId, 'z1');
      expect(c.read(projectsViewModelProvider).value!.single.name, 'shop');
      expect([for (final a in c.read(workspaceViewModelProvider('c0')).attachments) a.name], ['srs.txt']);
    });

    testWidgets('becomes the reference of the next new chat', (tester) async {
      final c = await show(tester, withProjects([]), Routes.newChat);
      c.read(fileDropsProvider).drop([file('shop-main.zip', app)]);
      await settle(tester);
      expect(c.read(activeProjectIdProvider), 'z1');
      expect(find.textContaining('follows'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    test('that has no Flutter code changes nothing and says why', () async {
      final refs = <String>[];
      final c = await online(withProjects(refs));
      final said = await c.read(workspaceViewModelProvider('c0').notifier).attach([file('site.zip', zip({'index.js': 'x'}))]);
      expect(said.single, contains('No Flutter code'));
      expect(refs, isEmpty);
      expect(c.read(workspaceViewModelProvider('c0')).attachments, isEmpty);
    });

    test('may be bigger than a document, but not without end', () async {
      final refs = <String>[];
      final c = await online(withProjects(refs));
      final vm = c.read(workspaceViewModelProvider('c0').notifier);
      await vm.attach([file('shop-main.zip', app, size: 60 * 1024 * 1024)]);
      expect(refs, ['z1']);
      expect((await vm.attach([file('shop-main.zip', app, size: 101 * 1024 * 1024)])).single, contains('100 MB'));
      expect(refs, ['z1']);
    });

    testWidgets('has a button on the projects page', (tester) async {
      await show(tester, Server(), Routes.projects);
      expect(find.text('Choose .zip'), findsOneWidget);
    });
  });
}
