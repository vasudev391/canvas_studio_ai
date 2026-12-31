import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/router/app_router.dart';
import '../../../core/router/routes.dart';
import '../../../data/models/models.dart';
import '../../../services/attention.dart';
import '../../../services/intake.dart' show wasStopped;
import '../../../services/srs_check.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../settings/view_model/settings_view_model.dart';

/// How the last answer of a chat ended.
enum ChatOutcome {
  done('Finished'),
  yourTurn('Your turn'),
  failed('It didn’t work');

  const ChatOutcome(this.label);
  final String label;
}

/// null: nothing was answered yet, or I stopped it myself.
ChatOutcome? outcomeOf(List<ChatMessage> messages) {
  final last = messages.lastOrNull;
  if (last == null || last.sender != Sender.ai || last.pending) return null;
  if (last.error) return wasStopped(last.text) ? null : ChatOutcome.failed;
  return last.revision != null || SrsReport.parse(last.text) != null ? ChatOutcome.done : ChatOutcome.yourTurn;
}

class ChatNotice {
  const ChatNotice(this.chatId, this.title, this.outcome);
  final String chatId, title;
  final ChatOutcome outcome;
  String get text => switch (outcome) {
        ChatOutcome.done => '“$title” is finished',
        ChatOutcome.yourTurn => '“$title” is waiting for you',
        ChatOutcome.failed => '“$title” didn’t work',
      };
}

class NoticesState {
  const NoticesState({this.working = const {}, this.marks = const {}, this.latest});
  final Set<String> working; // chats the AI works on
  final Map<String, ChatOutcome> marks; // ended while I was elsewhere in the app
  final ChatNotice? latest; // to show in the app

  NoticesState copyWith({Set<String>? working, Map<String, ChatOutcome>? marks, ChatNotice? latest}) =>
      NoticesState(working: working ?? this.working, marks: marks ?? this.marks, latest: latest ?? this.latest);
}

/// Tells me when the AI is done, or needs me: a mark in the chat list, a
/// message in the app, a sound, and the browser's notification.
class NoticesViewModel extends Notifier<NoticesState> {
  @override
  NoticesState build() => const NoticesState();

  String? _open; // the chat on screen
  bool _asked = false; // for the browser’s permission, once per visit

  Attention get _attention => ref.read(attentionProvider);

  void opened(String? chatId) {
    _open = chatId;
    if (state.marks.containsKey(chatId)) state = state.copyWith(marks: {...state.marks}..remove(chatId));
  }

  void working(String chatId, bool on) {
    state = state.copyWith(working: on ? {...state.working, chatId} : ({...state.working}..remove(chatId)), marks: on ? ({...state.marks}..remove(chatId)) : null);
    if (on && !_asked && ref.read(settingsViewModelProvider).browserNotice && _attention.permission == NoticePermission.notAsked) {
      _asked = true;
      _attention.ask();
    }
  }

  void finished(String chatId) {
    final chat = ref.read(chatByIdProvider(chatId));
    final outcome = chat == null ? null : outcomeOf(chat.messages);
    if (outcome == null) return;
    final settings = ref.read(settingsViewModelProvider);
    if (settings.sound) _attention.ring();
    if (settings.browserNotice && _attention.away && _attention.permission == NoticePermission.allowed) {
      _attention.notify(outcome.label, chat!.title, onOpen: () {
        if (ref.mounted) ref.read(routerProvider).go(Routes.chat(chatId));
      });
    }
    if (_open != chatId) state = state.copyWith(marks: {...state.marks, chatId: outcome}, latest: ChatNotice(chatId, chat!.title, outcome));
  }
}

final noticesProvider = NotifierProvider<NoticesViewModel, NoticesState>(NoticesViewModel.new);
