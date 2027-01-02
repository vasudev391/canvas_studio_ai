import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nj_ui_studio/core/di/providers.dart';
import 'package:nj_ui_studio/core/storage/tab_storage.dart';
import 'package:nj_ui_studio/core/theme/app_theme.dart';
import 'package:nj_ui_studio/core/theme/studio_colors.dart';
import 'package:nj_ui_studio/features/settings/view_model/settings_view_model.dart';

void main() {
  test('NJ Theme is kept after a refresh and is a light theme', () {
    final kept = MemoryTabStorage();
    ProviderContainer open() {
      final c = ProviderContainer(overrides: [deviceStorageProvider.overrideWithValue(kept)]);
      addTearDown(c.dispose);
      return c;
    }

    open().read(settingsViewModelProvider.notifier).setAppearance(Appearance.nj);
    final again = open().read(settingsViewModelProvider);
    expect((again.appearance, again.themeMode), (Appearance.nj, ThemeMode.light));
  });

  test('a theme saved before NJ Theme existed still loads', () {
    final kept = MemoryTabStorage()..write('nj.settings', '{"theme":"light"}');
    final c = ProviderContainer(overrides: [deviceStorageProvider.overrideWithValue(kept)]);
    addTearDown(c.dispose);
    expect(c.read(settingsViewModelProvider).appearance, Appearance.light);
  });

  test('NJ Theme uses the three njgroup.in colours', () {
    final t = buildStudioTheme(Brightness.light, colors: StudioColors.nj);
    expect(t.colorScheme.primary, const Color(0xFF1268C0));
    expect(t.colorScheme.secondary, const Color(0xFFE11B22));
    expect(t.colorScheme.surface, const Color(0xFFFFFFFF));
    expect(t.extension<StudioColors>(), same(StudioColors.nj));
  });
}
