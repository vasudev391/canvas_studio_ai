import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

/// App preferences. (Next step: save them with shared_preferences.)
class SettingsViewModel extends Notifier<SettingsState> {
  @override
  SettingsState build() => const SettingsState();

  void setTheme(ThemeMode m) => state = state.copyWith(themeMode: m);
  void toggleAskBeforeNewWidget() => state = state.copyWith(askBeforeNewWidget: !state.askBeforeNewWidget);
  void setCompact(bool v) => state = state.copyWith(compact: v);
}

final settingsViewModelProvider = NotifierProvider<SettingsViewModel, SettingsState>(SettingsViewModel.new);
