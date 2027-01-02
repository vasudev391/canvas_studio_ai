import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/monitoring/error_reporter.dart';
import '../../../core/network/api_client.dart';
import '../../../data/models/models.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';

/// The Flutter code of a chat's screens, one Dart file for each revision.
class FlutterCodeState {
  const FlutterCodeState({this.codes = const {}, this.making, this.errors = const {}});
  final Map<String, FlutterCode> codes; // by revision id
  final String? making; // the revision whose code is being written
  final Map<String, String> errors; // by revision id: why it didn't work

  FlutterCodeState copyWith({Map<String, FlutterCode>? codes, Object? making = _keep, Map<String, String>? errors}) =>
      FlutterCodeState(codes: codes ?? this.codes, making: making == _keep ? this.making : making as String?, errors: errors ?? this.errors);
}

const _keep = Object();

/// Makes the Flutter code of a screen when asked, and keeps the newest ones in
/// this browser, so a refresh doesn't ask the model again. Nothing goes into the
/// chat or the database: the HTML stays the screen.
class FlutterCodeViewModel extends Notifier<FlutterCodeState> {
  FlutterCodeViewModel(this.chatId);
  final String chatId;

  static const storageKey = 'nj.flutterCode';
  static const kept = 12; // files kept in the browser, of all chats together

  @override
  FlutterCodeState build() => FlutterCodeState(codes: {
        for (final e in _stored().entries)
          if (e.key.startsWith('$chatId/')) e.value.revisionId: e.value,
      });

  /// The code of [revision], when it was made from this same screen.
  FlutterCode? codeOf(Revision revision) {
    final code = state.codes[revision.id];
    final size = revision.size ?? revision.html.length;
    return code != null && (code.htmlSize == 0 || size == 0 || code.htmlSize == size) ? code : null;
  }

  /// Asks the model for the Flutter code of [revision]. Returns whether it worked.
  Future<bool> make(Revision revision) async {
    if (state.making != null) return false;
    final chat = ref.read(chatByIdProvider(chatId));
    if (chat == null) return false;
    state = state.copyWith(making: revision.id, errors: {...state.errors}..remove(revision.id));
    try {
      final llm = (await ref.read(aiModelsViewModelProvider.future)).active;
      if (llm == null) throw const ApiException('No AI model is set up. Add one in Settings → AI model.');
      final code = await ref.read(chatRepositoryProvider).flutterCode(chat: chat, revision: revision, provider: llm);
      if (!ref.mounted) return false;
      final made = code.htmlSize == 0 ? code.withHtmlSize(revision.size ?? revision.html.length) : code;
      state = state.copyWith(making: null, codes: {...state.codes, revision.id: made});
      _store(made);
      return true;
    } catch (e, st) {
      if (e is! ApiException) reportError(e, st);
      if (ref.mounted) state = state.copyWith(making: null, errors: {...state.errors, revision.id: e is ApiException ? e.message : e.toString()});
      return false;
    }
  }

  /// Ends the work at the server. The browser-only mode can't stop a model.
  Future<void> stop() async {
    if (state.making == null) return;
    try {
      await ref.read(chatRepositoryProvider).stop(chatId);
    } catch (_) {} // the error of make() says what happened
  }

  Map<String, FlutterCode> _stored() {
    try {
      final j = jsonDecode(ref.read(deviceStorageProvider).read(storageKey) ?? '{}') as Map<String, dynamic>;
      return {for (final e in j.entries) e.key: FlutterCode.fromJson(e.value as Map<String, dynamic>)};
    } catch (_) {
      return {}; // written by something else
    }
  }

  void _store(FlutterCode code) {
    final all = {..._stored(), '$chatId/${code.revisionId}': code};
    final newest = all.entries.toList()..sort((a, b) => b.value.time.compareTo(a.value.time));
    try {
      ref.read(deviceStorageProvider).write(storageKey, jsonEncode({for (final e in newest.take(kept)) e.key: e.value.toJson()}));
    } catch (_) {
      // The browser's storage is full: the code stays until a refresh.
    }
  }
}

final flutterCodeViewModelProvider = NotifierProvider.family<FlutterCodeViewModel, FlutterCodeState, String>(FlutterCodeViewModel.new);
