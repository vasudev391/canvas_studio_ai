import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../../services/intake.dart';
import '../../ai_model/view/model_picker.dart';
import '../../chat/view/chat_composer.dart';
import '../../chat/view/file_drop_area.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view/reference_picker.dart';
import '../view_model/workspace_view_model.dart';
import 'chat_panel.dart';
import 'message_list.dart';

/// A chat that has no screen yet: messages above, the chat box below, in the
/// same place as on the New chat page. The design workspace takes over when a
/// plan is approved (see WorkspaceView).
class ConversationView extends ConsumerStatefulWidget {
  const ConversationView({super.key, required this.chatId});
  final String chatId;
  @override
  ConsumerState<ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends ConsumerState<ConversationView> with ChatBoxText {
  @override
  String get chatId => widget.chatId;

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    final ws = ref.watch(workspaceViewModelProvider(widget.chatId));
    final vm = ref.read(workspaceViewModelProvider(widget.chatId).notifier);
    if (chat == null) return const SizedBox.shrink();
    watchEditing();
    final msgs = chat.messages;
    final waiting = planToConfirm(msgs) >= 0;
    final hasText = input.text.trim().isNotEmpty || ws.attachments.isNotEmpty || ws.editing;

    return FileDropArea(onFiles: vm.attach, child: LayoutBuilder(builder: (context, box) {
      final pad = box.maxWidth < Breakpoints.phone ? 16.0 : 40.0;
      Widget line(Widget child) => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1440), child: child));
      return Column(children: [
        Expanded(
          child: MessageList(
            count: msgs.length,
            working: ws.generating,
            padding: EdgeInsets.fromLTRB(pad, 24, pad, 20),
            itemBuilder: (context, i) => Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 20),
              child: line(Align(
                alignment: msgs[i].sender == Sender.user ? Alignment.centerRight : Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: MessageView(chatId: widget.chatId, index: i, msg: msgs[i], received: 0, talking: true),
                ),
              )),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 0, pad, pad * 0.6),
          child: line(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            EditingNotice(chatId: widget.chatId),
            ChatComposer(
            controller: input,
            focusNode: inputFocus,
            hint: waiting ? 'Say “start” to build it, or ask or change anything' : 'Write a message',
            attachments: ws.attachments,
            onPick: pickInto,
            onRemove: vm.removeAttachment,
            onSend: hasText && !ws.generating && !vm.readingFiles ? sendInput : null,
            busy: ws.generating,
            onStop: vm.stop,
            stopping: ws.stopping,
            sendTooltip: vm.readingFiles ? 'Your files are still being read' : hasText ? 'Send · Enter' : 'Write a message first',
            chips: [
              ReferencePicker(chatId: widget.chatId),
              const ModelPickerChip(),
            ],
          )])),
        ),
      ]);
    }));
  }
}
