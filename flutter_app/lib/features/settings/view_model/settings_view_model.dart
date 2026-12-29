import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';

class SettingsState {
  const SettingsState({this.themeMode = ThemeMode.dark, this.askBeforeNewWidget = true, this.compact = false});
  final ThemeMode themeMode;
  final bool askBeforeNewWidget;
  final bool compact;

  SettingsState copyWith({ThemeMode? themeMode, bool? askBeforeNewWidget, bool? compact}) => SettingsState(
        themeMode: themeMode ?? this.themeMode,
        askBeforeNewWidget: askBeforeNewWidget ?? this.askBeforeNewWidget,
        compact: compact ?? this.compact,
      );
}

/// App preferences, kept in this browser.
class SettingsViewModel extends Notifier<SettingsState> {
  static const _key = 'nj.settings';

  @override
  SettingsState build() {
    const usual = SettingsState();
    try {
      final j = jsonDecode(ref.read(deviceStorageProvider).read(_key) ?? '{}') as Map;
      return usual.copyWith(themeMode: ThemeMode.values.asNameMap()[j['theme']], askBeforeNewWidget: j['ask'] as bool?, compact: j['compact'] as bool?);
    } catch (_) {
      return usual; // written by something else
    }
  }

  void setTheme(ThemeMode m) => _set(state.copyWith(themeMode: m));
  void toggleAskBeforeNewWidget() => _set(state.copyWith(askBeforeNewWidget: !state.askBeforeNewWidget));
  void setCompact(bool v) => _set(state.copyWith(compact: v));

  void _set(SettingsState s) {
    state = s;
    try {
      ref.read(deviceStorageProvider).write(_key, jsonEncode({'theme': s.themeMode.name, 'ask': s.askBeforeNewWidget, 'compact': s.compact}));
    } catch (_) {
      // The browser's storage is full: the choice holds until a refresh.
    }
  }
}

final settingsViewModelProvider = NotifierProvider<SettingsViewModel, SettingsState>(SettingsViewModel.new);
