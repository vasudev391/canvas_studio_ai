import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../../workspace/view_model/workspace_view_model.dart';

class WelcomeState {
  const WelcomeState({this.mode = InputKind.prompt, this.starting = false});
  final InputKind mode;
  final bool starting;
}

/// New chat: pick an input mode and start the first generation.
class WelcomeViewModel extends Notifier<WelcomeState> {
  @override
  WelcomeState build() => const WelcomeState();

  void setMode(InputKind m) => state = WelcomeState(mode: m);

  /// Creates the chat and starts generating. Returns the new chat id so the
  /// view can navigate to it straight away.
  Future<String?> start(String prompt) async {
    final project = ref.read(activeProjectProvider);
    if (prompt.trim().isEmpty || project == null || state.starting) return null;
    state = WelcomeState(mode: state.mode, starting: true);
    final chat = await ref.read(chatsViewModelProvider.notifier).create(prompt: prompt, projectId: project.id, input: state.mode);
    // Fire and forget: the workspace shows progress as it streams in.
    ref.read(workspaceViewModelProvider(chat.id).notifier).send(prompt);
    if (ref.mounted) state = WelcomeState(mode: state.mode);
    return chat.id;
  }
}

final welcomeViewModelProvider = NotifierProvider<WelcomeViewModel, WelcomeState>(WelcomeViewModel.new);
