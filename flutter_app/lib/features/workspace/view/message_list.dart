import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../services/file_service.dart';
import '../view_model/workspace_view_model.dart';

/// The messages of a chat, newest at the bottom, right above the chat box.
/// Stays at the newest one, unless I scrolled up to read.
class MessageList extends StatefulWidget {
  const MessageList({super.key, required this.count, required this.working, required this.padding, required this.itemBuilder});
  final int count;
  final bool working; // the last message is being written
  final EdgeInsets padding;
  final Widget Function(BuildContext context, int index) itemBuilder;
  @override
  State<MessageList> createState() => _MessageListState();
}

class _MessageListState extends State<MessageList> {
  final _scroll = ScrollController();
  bool _away = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final away = _scroll.offset > 200;
      if (away != _away) setState(() => _away = away);
    });
  }

  @override
  void didUpdateWidget(MessageList old) {
    super.didUpdateWidget(old);
    if (widget.working && !old.working) WidgetsBinding.instance.addPostFrameCallback((_) => _toLatest()); // I sent something
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _toLatest() {
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Stack(children: [
      Positioned.fill(
        child: ListView.builder(
          controller: _scroll,
          reverse: true,
          padding: widget.padding,
          itemCount: widget.count,
          findChildIndexCallback: (key) => widget.count - 1 - (key as ValueKey<int>).value,
          itemBuilder: (context, at) {
            final i = widget.count - 1 - at;
            return KeyedSubtree(key: ValueKey(i), child: widget.itemBuilder(context, i));
          },
        ),
      ),
      if (_away)
        Positioned(
          left: 0,
          right: 0,
          bottom: 10,
          child: Center(
            child: Material(
              color: c.bg2,
              elevation: 3,
              shape: CircleBorder(side: BorderSide(color: c.lineStrong)),
              child: StudioIconButton(icon: Icons.arrow_downward, tooltip: 'Jump to latest', size: 36, onPressed: _toLatest),
            ),
          ),
        ),
    ]);
  }
}

/// Above the chat box while my last message is being changed.
class EditingNotice extends ConsumerWidget {
  const EditingNotice({super.key, required this.chatId});
  final String chatId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(workspaceViewModelProvider(chatId).select((s) => s.editing))) return const SizedBox.shrink();
    final c = StudioColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        Icon(Icons.edit_outlined, size: 14, color: c.accent),
        const SizedBox(width: 6),
        Expanded(
          child: Tooltip(
            message: 'It takes the place of your last message and its answer. Files stay attached.',
            child: Text('Editing your last message', style: TextStyle(fontSize: 12, color: c.text2)),
          ),
        ),
        TextButton(onPressed: ref.read(workspaceViewModelProvider(chatId).notifier).cancelEdit, child: const Text('Cancel')),
      ]),
    );
  }
}

/// Above the chat box when a part of the screen was tapped.
class PickedNotice extends ConsumerWidget {
  const PickedNotice({super.key, required this.chatId});
  final String chatId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final part = ref.watch(workspaceViewModelProvider(chatId).select((s) => s.part));
    if (part == null) return const SizedBox.shrink();
    final c = StudioColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        Icon(Icons.ads_click, size: 14, color: c.accent),
        const SizedBox(width: 6),
        Expanded(child: Text(part.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.text2))),
        StudioIconButton(icon: Icons.close, tooltip: 'Change the whole screen instead', size: 26, onPressed: () => ref.read(workspaceViewModelProvider(chatId).notifier).pick(null)),
      ]),
    );
  }
}

/// The text box of a chat: keeps what is typed while it is off the screen, and
/// gets my last message to change it.
mixin ChatBoxText<W extends ConsumerStatefulWidget> on ConsumerState<W> {
  String get chatId;
  WorkspaceViewModel get _vm => ref.read(workspaceViewModelProvider(chatId).notifier);
  late final input = TextEditingController(text: _vm.draft);
  final inputFocus = FocusNode();
  late final WorkspaceViewModel _kept = _vm;

  @override
  void initState() {
    super.initState();
    input.addListener(() => setState(() => _kept.draft = input.text));
  }

  @override
  void dispose() {
    input.dispose();
    inputFocus.dispose();
    super.dispose();
  }

  /// Call in build.
  void watchEditing() => ref.listen(workspaceViewModelProvider(chatId).select((s) => (s.editing, s.typeHere)), (old, now) {
        _show(_kept.draft);
        if (now.$1 || old?.$2 != now.$2) inputFocus.requestFocus();
      });

  void _show(String text) {
    if (input.text != text) input.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  void sendInput() {
    final ws = ref.read(workspaceViewModelProvider(chatId));
    if ((input.text.trim().isEmpty && ws.attachments.isEmpty && !ws.editing) || ws.generating || _kept.readingFiles) return;
    final text = input.text;
    _kept.send(text, accepted: () {
      if (mounted && input.text == text) _show(_kept.draft);
    });
  }

  Future<void> pickInto(PickKind kind) async {
    final said = await _kept.pickFiles(kind: kind);
    if (mounted && said.isNotEmpty) showStudioSnack(context, said.join(' '));
  }
}
