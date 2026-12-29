import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/theme/app_theme.dart';
import 'package:nj_ui_studio/core/widgets/common.dart';

void main() {
  testWidgets('a long page can be moved by pulling its scrollbar', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildStudioTheme(Brightness.dark),
      home: Scaffold(body: PageBody(children: [for (var i = 0; i < 100; i++) SizedBox(height: 40, child: Text('row $i'))])),
    ));
    await t.pumpAndSettle();
    final before = t.getTopLeft(find.text('row 0')).dy;
    await t.dragFrom(const Offset(796, 20), const Offset(0, 200), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(before - t.getTopLeft(find.text('row 0')).dy, greaterThan(800));
  }, variant: const TargetPlatformVariant({TargetPlatform.linux, TargetPlatform.windows, TargetPlatform.macOS}));
}
