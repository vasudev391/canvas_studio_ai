import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/services/project_scanner.dart';

ProjectFile f(String path, String text) => (path: path, text: text);

void main() {
  test('keeps module code only', () {
    expect(
      ProjectScanner.wanted([
        'pubspec.yaml', 'lib/a.dart', 'lib/a.g.dart', 'lib/web/b.dart', 'test/a_test.dart', 'build/x.dart',
        'modules/loan/pubspec.yaml', 'modules/loan/lib/c.dart', 'modules/loan/android/d.dart', '.dart_tool/e.dart',
      ]),
      ['pubspec.yaml', 'lib/a.dart', 'lib/web/b.dart', 'modules/loan/pubspec.yaml', 'modules/loan/lib/c.dart'],
    );
  });

  test('the same colour name in two modules keeps both values', () async {
    final s = await ProjectScanner.scan('demo', [
      f('utilities/pubspec.yaml', 'name: utilities'),
      f('utilities/lib/c.dart', 'static const primary = Color(0xFF0A4D8C);'),
      f('loan/pubspec.yaml', 'name: loan'),
      f('loan/lib/c.dart', 'static const primary = Color(0xFFFF6B3D);'),
    ]);
    expect(s.profile.colors.map((c) => c.name), ['primary (loan)', 'primary (utilities)']);
    expect(s.profile.colors.map((c) => c.hex), ['#FF6B3D', '#0A4D8C']);
    expect(s.profile.modules, ['loan', 'utilities']);
    expect(s.name, 'demo');
  });

  test('the same name and value appears once', () async {
    final s = await ProjectScanner.scan('demo', [
      f('a/pubspec.yaml', 'name: a'),
      f('a/lib/c.dart', 'const primary = Color(0xFF0A4D8C);'),
      f('b/pubspec.yaml', 'name: b'),
      f('b/lib/c.dart', 'const primary = Color(0xFF0A4D8C);'),
    ]);
    expect(s.profile.colors.single.name, 'primary');
  });

  test('says which modules are outside the folder', () async {
    final s = await ProjectScanner.scan('x', [
      f('pubspec.yaml', '''
name: main_app
dependencies:
  path: ^1.9.0
  loan:
    path: modules/loan
  shared:
    path: "../shared" # next to this folder
  inline: {path: ../inline_one}
  from_git:
    git:
      url: https://example.com/x.git
      path: packages/x
'''),
      f('modules/loan/pubspec.yaml', 'name: loan'),
      f('modules/loan/lib/a.dart', 'class A {}'),
    ]);
    expect(s.name, 'main_app');
    expect(s.profile.missingModules, ['inline', 'shared']);
  });

  test('loose files without a pubspec still work', () async {
    final s = await ProjectScanner.scan('theme', [f('colors.dart', 'const ink = Color(0xFF111111);')]);
    expect((s.name, s.profile.colors.single.name), ('theme', 'ink'));
    expect(s.profile.modules, isEmpty);
  });

  test('widgets of the same name are one, with every use counted', () async {
    final s = await ProjectScanner.scan('demo', [
      f('a/pubspec.yaml', 'name: a'),
      f('a/lib/w.dart', 'class AppCard extends StatelessWidget {}\nx() => [AppCard(), AppCard()];'),
      f('b/pubspec.yaml', 'name: b'),
      f('b/lib/w.dart', 'class AppCard<T> extends StatelessWidget {}\nclass _Own extends StatelessWidget {}\ny() => AppCard();'),
    ]);
    expect(s.profile.widgets.map((w) => (w.name, w.uses, w.kind)), [('AppCard', 3, 'Card')]);
  });

  test('sizes come from numbers and from the project’s own constants', () async {
    final s = await ProjectScanner.scan('demo', [
      f('lib/a.dart', '''
class AppSize { static const double s16 = 16.0; static const small = 8; }
class Other { static const small = 40; }
final a = TextStyle(fontSize: 14.sp), b = TextStyle(fontSize: AppSize.s16), c = TextStyle(fontSize: unknown);
final p = EdgeInsets.symmetric(horizontal: 12, vertical: AppSize.small), r = BorderRadius.circular(6.r);
'''),
    ]);
    expect(s.profile.type.map((t) => t.size), [16, 14]);
    expect(s.profile.spacing, [8, 12]);
    expect(s.profile.radii, [6]);
  });

  test('a very large project is read in a few seconds', () async {
    final files = [
      f('pubspec.yaml', 'name: big'),
      for (var i = 0; i < 3000; i++) f('lib/f$i.dart', 'class W${i % 500} extends StatelessWidget {}\n${'x() => W${(i * 7) % 500}(child: Text("a"));\n' * 40}'),
    ];
    final clock = Stopwatch()..start();
    final s = await ProjectScanner.scan('big', files);
    expect(s.profile.widgets, hasLength(500));
    expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
  });
}
