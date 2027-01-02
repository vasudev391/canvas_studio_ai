import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';

/// The choices under Settings > Appearance. NJ Theme is a light theme in the
/// colours of njgroup.in.
enum Appearance {
  dark(ThemeMode.dark),
  light(ThemeMode.light),
  system(ThemeMode.system),
  nj(ThemeMode.light);

  const Appearance(this.themeMode);
  final ThemeMode themeMode;
}

/// The language of the code in the Code tab. The screen on the canvas is
/// always HTML; Flutter code is made from it.
enum CodeLanguage {
  html('HTML', '.html'),
  flutter('Flutter', '.dart');

  const CodeLanguage(this.label, this.extension);
  final String label;
  final String extension;
}

class SettingsState {
  const SettingsState({this.codeLanguage = CodeLanguage.html, this.appearance = Appearance.dark, this.askBeforeNewWidget = true, this.compact = false, this.chatListOpen = true, this.adminMenuOpen = true, this.browserNotice = true, this.sound = true});
  final Appearance appearance;
  final CodeLanguage codeLanguage;
  ThemeMode get themeMode => appearance.themeMode;
  final bool askBeforeNewWidget;
  final bool compact;
  final bool chatListOpen; // beside a chat, on a wide window
  final bool adminMenuOpen; // false: only its icons
  final bool browserNotice; // when the AI is done
  final bool sound;

  SettingsState copyWith({CodeLanguage? codeLanguage, Appearance? appearance, bool? askBeforeNewWidget, bool? compact, bool? chatListOpen, bool? adminMenuOpen, bool? browserNotice, bool? sound}) => SettingsState(
        appearance: appearance ?? this.appearance,
        codeLanguage: codeLanguage ?? this.codeLanguage,
        askBeforeNewWidget: askBeforeNewWidget ?? this.askBeforeNewWidget,
        compact: compact ?? this.compact,
        chatListOpen: chatListOpen ?? this.chatListOpen,
        adminMenuOpen: adminMenuOpen ?? this.adminMenuOpen,
        browserNotice: browserNotice ?? this.browserNotice,
        sound: sound ?? this.sound,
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
      return usual.copyWith(
        appearance: Appearance.values.asNameMap()[j['theme']],
        codeLanguage: CodeLanguage.values.asNameMap()[j['code']],
        askBeforeNewWidget: j['ask'] as bool?,
        compact: j['compact'] as bool?,
        chatListOpen: j['chatList'] as bool?,
        adminMenuOpen: j['adminMenu'] as bool?,
        browserNotice: j['notice'] as bool?,
        sound: j['sound'] as bool?,
      );
    } catch (_) {
      return usual; // written by something else
    }
  }

  void setTheme(ThemeMode m) => setAppearance(Appearance.values.byName(m.name));
  void setAppearance(Appearance a) => _set(state.copyWith(appearance: a));
  void setCodeLanguage(CodeLanguage l) => _set(state.copyWith(codeLanguage: l));
  void toggleAskBeforeNewWidget() => _set(state.copyWith(askBeforeNewWidget: !state.askBeforeNewWidget));
  void toggleChatList() => _set(state.copyWith(chatListOpen: !state.chatListOpen));
  void toggleAdminMenu() => _set(state.copyWith(adminMenuOpen: !state.adminMenuOpen));
  void setBrowserNotice(bool v) => _set(state.copyWith(browserNotice: v));
  void setSound(bool v) => _set(state.copyWith(sound: v));
  void setCompact(bool v) => _set(state.copyWith(compact: v));

  void _set(SettingsState s) {
    state = s;
    try {
      ref.read(deviceStorageProvider).write(
            _key,
            jsonEncode({
              'theme': s.appearance.name,
              'code': s.codeLanguage.name,
              'ask': s.askBeforeNewWidget,
              'compact': s.compact,
              'chatList': s.chatListOpen,
              'adminMenu': s.adminMenuOpen,
              'notice': s.browserNotice,
              'sound': s.sound,
            }),
          );
    } catch (_) {
      // The browser's storage is full: the choice holds until a refresh.
    }
  }
}

final settingsViewModelProvider = NotifierProvider<SettingsViewModel, SettingsState>(SettingsViewModel.new);
