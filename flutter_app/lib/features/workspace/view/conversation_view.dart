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

/// A chat that has no screen yet: messages above, the chat box below, in the
/// same place as on the New chat page. The design workspace takes over when a
/// plan is approved (see WorkspaceView).
class ConversationView extends ConsumerStatefulWidget {
  const ConversationView({super.key, required this.chatId});
  final String chatId;
  @override
  ConsumerState<ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends ConsumerState<ConversationView> {
  late final _vm = ref.read(workspaceViewModelProvider(widget.chatId).notifier);
  late final _input = TextEditingController(text: _vm.draft);

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() => _vm.draft = _input.text));
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _send() {
    final text = _input.text;
    ref.read(workspaceViewModelProvider(widget.chatId).notifier).send(text, accepted: () {
      if (mounted && _input.text == text) _input.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    final ws = ref.watch(workspaceViewModelProvider(widget.chatId));
    final vm = ref.read(workspaceViewModelProvider(widget.chatId).notifier);
    if (chat == null) return const SizedBox.shrink();
    final msgs = chat.messages;
    final waiting = planToConfirm(msgs) >= 0;
    final hasText = _input.text.trim().isNotEmpty || ws.attachments.isNotEmpty;

    return FileDropArea(onFiles: vm.addAttachments, child: LayoutBuilder(builder: (context, box) {
      final pad = box.maxWidth < Breakpoints.phone ? 16.0 : 40.0;
      Widget line(Widget child) => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1440), child: child));
      return Column(children: [
        Expanded(
          // Newest at the bottom, right above the chat box.
          child: ListView.builder(
            reverse: true,
            padding: EdgeInsets.fromLTRB(pad, 24, pad, 20),
            itemCount: msgs.length,
            findChildIndexCallback: (key) => msgs.length - 1 - (key as ValueKey<int>).value,
            itemBuilder: (context, at) {
              final i = msgs.length - 1 - at;
              final mine = msgs[i].sender == Sender.user;
              return Padding(
                key: ValueKey(i),
                padding: EdgeInsets.only(top: i == 0 ? 0 : 20),
                child: line(Align(
                  alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: MessageView(chatId: widget.chatId, index: i, msg: msgs[i], received: 0, talking: true),
                  ),
                )),
              );
            },
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 0, pad, pad * 0.6),
          child: line(ChatComposer(
            controller: _input,
            hint: waiting ? 'Say “start” to build it, or ask or change anything' : 'Write a message',
            attachments: ws.attachments,
            onPick: (kind) => vm.pickFiles(kind: kind),
            onRemove: vm.removeAttachment,
            onSend: hasText && !ws.generating ? _send : null,
            busy: ws.generating,
            sendTooltip: hasText ? 'Send · Enter' : 'Write a message first',
            chips: [
              ReferencePicker(chatId: widget.chatId),
              const ModelPickerChip(),
            ],
          )),
        ),
      ]);
    }));
  }
}
