import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../chat/view/screens_loader.dart';
import '../../../data/models/models.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../view_model/workspace_view_model.dart';
import 'chat_panel.dart';
import 'conversation_view.dart';
import 'preview_canvas.dart';

/// The main IDE workspace for one chat: preview in the centre, AI chat on
/// the right. Narrow windows switch between the two with a toggle.
class WorkspaceView extends ConsumerStatefulWidget {
  const WorkspaceView({super.key, required this.chatId});
  final String chatId;
  @override
  ConsumerState<WorkspaceView> createState() => _WorkspaceViewState();
}

enum _Pane { preview, chat }

class _WorkspaceViewState extends ConsumerState<WorkspaceView> {
  _Pane pane = _Pane.preview;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final chats = ref.watch(chatsViewModelProvider);
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    final settings = ref.watch(previewSettingsProvider);
    final generating = ref.watch(workspaceViewModelProvider(widget.chatId).select((s) => s.generating));

    // Show errors from the ViewModel as a snackbar.
    ref.listen(workspaceViewModelProvider(widget.chatId).select((s) => s.error), (_, err) {
      if (err != null) showStudioSnack(context, err);
    });

    // On a phone, the change to a tapped part is written in the chat.
    ref.listen(workspaceViewModelProvider(widget.chatId).select((s) => s.part), (_, part) {
      if (part != null && pane != _Pane.chat) setState(() => pane = _Pane.chat);
    });

    // On a phone, a new screen is worth leaving the chat for; a question isn't.
    ref.listen(chatByIdProvider(widget.chatId).select((c) => c?.current?.id), (_, id) {
      if (id != null && pane != _Pane.preview) setState(() => pane = _Pane.preview);
    });

    if (chat == null || chats.hasError) return const NoChat();

    // The answer isn't here: after a refresh the AI may still be working on it.
    if (chat.messages.lastOrNull?.sender == Sender.user) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? ref.read(workspaceViewModelProvider(widget.chatId).notifier).resume() : null);
    }

    // Until a plan is approved there is nothing to preview: just talk. If a build
    // fails, the conversation is back with the plan and what went wrong.
    final approved = !(chat.messages.where((m) => m.plan != null).lastOrNull?.plan?.waiting ?? true);
    if (chat.revisions.isEmpty && !(generating && approved)) return ConversationView(chatId: widget.chatId);

    if (chat.partial) return ScreensLoader(chatId: widget.chatId, child: const SizedBox.shrink());

    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth >= 900) {
        return Row(children: [
          Expanded(child: _PreviewArea(chatId: widget.chatId)),
          AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            width: settings.chatPanelOpen ? (box.maxWidth > 1300 ? 380 : 340) : 44,
            decoration: BoxDecoration(color: c.bg1, border: Border(left: BorderSide(color: c.line))),
            child: settings.chatPanelOpen
                ? ChatPanel(chatId: widget.chatId)
                : Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: StudioIconButton(
                        icon: Icons.keyboard_double_arrow_left,
                        tooltip: 'Open chat panel',
                        onPressed: ref.read(previewSettingsProvider.notifier).toggleChatPanel,
                      ),
                    ),
                  ),
          ),
        ]);
      }
      // Narrow: one pane at a time.
      return Column(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(color: c.bg1, border: Border(bottom: BorderSide(color: c.line))),
          child: Row(children: [
            Segmented<_Pane>(values: _Pane.values, selected: pane, label: (p) => p == _Pane.preview ? 'Preview' : 'Chat', onChanged: (p) => setState(() => pane = p)),
            const Spacer(),
            if (generating) ...[
              SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
              const SizedBox(width: 8),
              Text('Generating…', style: TextStyle(fontSize: 12, color: c.text2)),
            ],
          ]),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: pane == _Pane.preview
                ? _PreviewArea(key: const ValueKey('p'), chatId: widget.chatId)
                : ColoredBox(
                    key: const ValueKey('c'),
                    color: c.bg1,
                    child: ChatPanel(chatId: widget.chatId, collapsible: false),
                  ),
          ),
        ),
      ]);
    });
  }
}

class _PreviewArea extends StatelessWidget {
  const _PreviewArea({super.key, required this.chatId});
  final String chatId;
  @override
  Widget build(BuildContext context) => Column(children: [
        PreviewToolbar(chatId: chatId),
        Expanded(child: PreviewCanvas(chatId: chatId)),
      ]);
}
