import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';
import '../../../services/file_service.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../../workspace/view_model/workspace_view_model.dart';

class WelcomeState {
  const WelcomeState({this.starting = false, this.attachments = const []});
  final bool starting;
  final List<Attachment> attachments;
  WelcomeState copyWith({bool? starting, List<Attachment>? attachments}) =>
      WelcomeState(starting: starting ?? this.starting, attachments: attachments ?? this.attachments);
}

/// New chat: describe a screen (optionally with files) and start generating.
class WelcomeViewModel extends Notifier<WelcomeState> {
  @override
  WelcomeState build() => const WelcomeState();

  Future<void> pickFiles(PickKind kind) async {
    final files = await ref.read(fileServiceProvider).pick(kind: kind);
    if (ref.mounted) addAttachments(files);
  }

  void addAttachments(List<Attachment> files) => state = state.copyWith(attachments: [...state.attachments, ...files]);

  void removeAttachment(String id) => state = state.copyWith(attachments: [for (final a in state.attachments) if (a.id != id) a]);

  /// Creates the chat and starts generating. Returns the new chat id so the
  /// view can navigate to it straight away.
  Future<String?> start(String prompt, {List<Attachment>? attachments, InputKind? input}) async {
    final files = attachments ?? state.attachments;
    if ((prompt.trim().isEmpty && files.isEmpty) || state.starting) return null;
    state = state.copyWith(starting: true);
    final title = prompt.trim().isNotEmpty ? prompt : files.first.name;
    final Chat chat;
    try {
      chat = await ref.read(chatsViewModelProvider.notifier).create(prompt: title, projectId: ref.read(activeProjectIdProvider), styleId: ref.read(activeStyleIdProvider), input: input ?? InputKind.prompt);
    } catch (_) {
      // The page must stay usable: the caller shows the error, the text stays.
      if (ref.mounted) state = state.copyWith(starting: false);
      rethrow;
    }
    // The choice belongs to this chat; the next new chat starts without one.
    ref.read(activeProjectIdProvider.notifier).clear();
    ref.read(activeStyleIdProvider.notifier).clear();
    final ws = ref.read(workspaceViewModelProvider(chat.id).notifier)..addAttachments(files);
    ws.send(prompt); // fire and forget: the workspace shows progress
    if (ref.mounted) state = const WelcomeState();
    return chat.id;
  }
}

final welcomeViewModelProvider = NotifierProvider<WelcomeViewModel, WelcomeState>(WelcomeViewModel.new);
