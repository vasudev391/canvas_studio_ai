import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nj_ui_studio/core/router/routes.dart';
import 'package:nj_ui_studio/data/models/models.dart';
import 'package:nj_ui_studio/features/analysis/view/analysis_view.dart';
import 'package:nj_ui_studio/features/workspace/view_model/workspace_view_model.dart';
import 'package:nj_ui_studio/services/kit_reader.dart';
import 'package:nj_ui_studio/services/project_folder.dart';
import 'package:nj_ui_studio/services/project_scanner.dart';
import 'package:nj_ui_studio/services/project_zip.dart';

import 'hardening_test.dart' show Server, chatOf, online, settle, show;

/// A made-up kit, in the files that docs/nj_design_kit_prompt.md asks for.
final kit = <String, String>{
  '01_modules.md': '# Modules',
  '02_tokens.json': jsonEncode([
    {'id': 'color.grey', 'type': 'color', 'value': '#F2F4F7', 'use': 'background', 'use_count': 3, 'status': 'FOUND'},
    {'id': 'color.primary', 'type': 'colour', 'value': 'Color(0xFF0A4D8C)', 'use': 'buttons', 'use_count': 90, 'status': 'FOUND'},
    {'id': 'color.new', 'type': 'color', 'value': '#123456', 'status': 'SUGGESTED'},
    {'id': 'text.title', 'type': 'text_style', 'value': {'family': 'Roboto', 'size': 16, 'weight': 600}, 'use_count': 20, 'status': 'FOUND'},
    {'id': 'text.body', 'type': 'text style', 'value': '14px / 20 400', 'use_count': 50, 'status': 'FOUND'},
    {'id': 'space.m', 'type': 'spacing', 'value': 16, 'status': 'FOUND'},
    {'id': 'space.card', 'type': 'padding', 'value': '12px 16px', 'status': 'FOUND'},
    {'id': 'radius.card', 'type': 'radius', 'value': '8', 'status': 'FOUND'},
  ]),
  '03_widgets.json': jsonEncode({'widgets': [
    {'id': 'nj_button', 'name': 'NjButton', 'module': 'utilities', 'purpose': 'Main action', 'use_count': 80, 'status': 'FOUND'},
    {'id': 'nj_new', 'name': 'NjNew', 'module': 'utilities', 'status': 'SUGGESTED'},
  ]}),
  'widgets/utilities_nj_button.html': '<button>Go</button>',
  'widgets/utilities_nj_new.html': '<b>no</b>',
  'widgets/pattern_text_value.html': '<div>Label Value</div>',
  'screens/detail.html': '<main>Detail</main>',
  '07_rules.md': 'MUST use NjButton.',
  '05_screens/loan/loan_form.md': '# private notes',
};
final index = jsonEncode([
  {'id': 'nj_button', 'kind': 'widget', 'module': 'utilities', 'purpose': 'Main action', 'keywords': ['save'], 'html_file': 'widgets/utilities_nj_button.html', 'status': 'FOUND'},
  {'id': 'pattern_text_value', 'kind': 'pattern', 'purpose': 'Label with value', 'keywords': <String>[], 'html_file': 'widgets/pattern_text_value.html', 'status': 'APPROVED'},
  {'id': 'nj_card', 'kind': 'widget', 'purpose': 'Card', 'html_file': 'widgets/missing.html', 'status': 'FOUND'},
  {'id': 'idea', 'kind': 'widget', 'html_file': 'widgets/utilities_nj_new.html', 'status': 'SUGGESTED'},
]);

List<ProjectFile> files(Map<String, String> m, [String at = '']) => [for (final e in m.entries) (path: '$at${e.key}', text: e.value)];
List<String> items(DesignProfile p) => [for (final i in p.kit['items'] as List) '${i['kind']} ${i['id']} ${i['html']}'];

void main() {
  test('a finished kit gives the values, the parts with their HTML, and the rules', () {
    final p = readKit(files({...kit, 'kit_index.json': index}))!;
    expect([for (final c in p.colors) '${c.name} ${c.hex}'], ['color.primary #0A4D8C', 'color.grey #F2F4F7']); // most used first
    expect(p.fontFamily, 'Roboto');
    expect([for (final t in p.type) (t.name, t.size, t.weight)], [('text.body', 14.0, 400), ('text.title', 16.0, 600)]);
    expect([p.spacing, p.radii], [[12, 16], [8]]);
    expect(items(p), ['widget nj_button <button>Go</button>', 'pattern pattern_text_value <div>Label Value</div>', 'widget nj_card ']);
    expect(p.kit['rules'], 'MUST use NjButton.');
    expect([for (final t in p.kit['tokens'] as List) t['id']], isNot(contains('color.new')));
    expect([for (final w in p.widgets) (w.name, w.kind, w.uses)], [('NjButton', 'Widget', 80), ('pattern_text_value', 'Pattern', 0), ('nj_card', 'Widget', 0)]);
    expect(DesignProfile.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>).kit, p.kit);
  });

  test('a kit that isn’t finished works with what is there', () {
    final p = readKit(files(kit))!;
    expect(items(p), ['widget nj_button <button>Go</button>', 'pattern pattern_text_value <div>Label Value</div>', 'screen detail <main>Detail</main>']);
    final only = readKit(files({'02_tokens.json': kit['02_tokens.json']!}))!;
    expect(only.colors, hasLength(2));
    expect(only.kit['items'], isEmpty);
    expect(readKit(files({'lib/a.dart': 'x'})), isNull);
  });

  test('a kit next to the code wins over what the scan found', () async {
    final scan = await ProjectScanner.scan('shop', [
      ...files({'pubspec.yaml': 'name: shop', 'lib/a.dart': 'static const old = Color(0xFF111111);\nclass NjButton extends StatelessWidget {}\nclass OnlyInCode extends StatelessWidget {}\nfinal x = NjButton();'}),
      ...files(kit, 'nj_design_kit/'),
    ]);
    expect(scan.name, 'shop');
    expect([for (final c in scan.profile.colors) c.name], ['color.primary', 'color.grey']);
    expect([for (final w in scan.profile.widgets) (w.name, w.uses)], [('NjButton', 80), ('text value', 0), ('OnlyInCode', 0)]);
    expect(scan.profile.copyWith(widgets: []).kit, isNotEmpty);
  });

  test('a damaged file is named', () {
    expect(() => readKit(files({'02_tokens.json': '[{"id": '})), throwsA(isA<FolderException>().having((e) => e.message, 'message', contains('02_tokens.json'))));
    expect(() => readKit(files({'02_tokens.json': '"text"'})), throwsA(isA<FolderException>()));
  });

  test('only the kit’s own files are read from a folder, wherever the kit is in it', () {
    final all = [...files(kit, 'docs/nj_design_kit/'), ...files({'pubspec.yaml': 'name: shop', 'lib/a.dart': '', 'docs/other.html': ''})];
    final read = ProjectScanner.wanted([for (final f in all) f.path]);
    expect(read, containsAll(['docs/nj_design_kit/02_tokens.json', 'docs/nj_design_kit/widgets/pattern_text_value.html', 'docs/nj_design_kit/07_rules.md', 'lib/a.dart']));
    expect(read, isNot(anyOf(contains('docs/other.html'), contains('docs/nj_design_kit/05_screens/loan/loan_form.md'))));
    expect(readKit(all)!.colors, hasLength(2));
  });

  test('a .zip with only the kit is fine', () {
    final a = Archive();
    for (final e in kit.entries) {
      a.addFile(ArchiveFile.bytes('nj_design_kit/${e.key}', utf8.encode(e.value)));
    }
    final f = readProjectZip('nj_design_kit.zip', Uint8List.fromList(ZipEncoder().encode(a)));
    expect((f.name, readKit(f.files)!.colors.length), ('nj_design_kit', 2));
  });

  testWidgets('the project page says what the kit holds and what is missing', (tester) async {
    final p = readKit(files({...kit, 'kit_index.json': index}))!;
    final s = Server();
    final before = s.first;
    s.first = (r) async {
      if (r.url.path == '/api/projects') return (200, {'projects': [{'id': 'k1', 'name': 'NJ kit', 'widget_count': 3}]});
      if (r.url.path == '/api/projects/k1/profile') return (200, p.toJson());
      return before == null ? null : before(r);
    };
    await show(tester, s, Routes.analysis('k1'));
    expect(find.byType(AnalysisView), findsOneWidget);
    expect(find.textContaining('2 widgets · 1 pattern · 0 screen types · rules'), findsOneWidget);
    expect(find.textContaining('nj_card'), findsWidgets);
    expect(find.textContaining('no HTML example'), findsOneWidget);
  });

  group('The design check', () {
    const report = 'Built it.\n\nDesign check: 1 value is not in NJ kit.\n• colour #d42e30 (1×), nearest danger #D32F2F';
    Server checked(List<String> asked) {
      final s = Server();
      s.first = (http.Request r) async {
        if (r.url.path == '/api/generate-ui') {
          return (200, {'reply': report, 'revision': {'id': 'D', 'note': '', 'created_at': '2026-12-30T00:00:00Z', 'html': '<html>red</html>'}});
        }
        if (r.url.path == '/api/chats/c0/fix-design') {
          asked.add(r.method);
          return (200, {'reply': 'Replaced 1 value.\n\nDesign check: everything matches NJ kit.', 'revision': {'id': 'E', 'note': '', 'created_at': '2026-12-30T00:01:00Z', 'html': '<html>fixed</html>'}});
        }
        return null;
      };
      return s;
    }

    testWidgets('has a button that repairs the newest screen', (tester) async {
      final asked = <String>[];
      final c = await show(tester, checked(asked), Routes.chat('c0'));
      await tester.runAsync(() => c.read(workspaceViewModelProvider('c0').notifier).send('Make it red'));
      await settle(tester);
      expect(find.text('Use the design’s values'), findsOneWidget);
      await tester.tap(find.text('Use the design’s values'));
      await settle(tester);
      expect(asked, ['POST']);
      expect(find.textContaining('everything matches'), findsOneWidget);
      expect(find.text('Use the design’s values'), findsNothing);
    });

    test('nothing is said to be checked when it wasn’t', () async {
      final s = Server();
      final c = await online(s);
      await c.read(workspaceViewModelProvider('c0').notifier).send('Make it green');
      final steps = [for (final m in chatOf(c).messages) for (final x in m.steps) x.label];
      expect(steps.join(), isNot(contains('validator')));
    });
  });
}
