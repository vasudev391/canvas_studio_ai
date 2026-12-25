import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/attachment_chip.dart';
import '../../../data/models/models.dart';
import '../../../services/file_service.dart';

/// The chat box of the New chat page and of a conversation: text, files, a
/// paperclip menu and the send arrow. Enter sends, Shift+Enter adds a line.
class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.hint,
    required this.attachments,
    required this.onPick,
    required this.onRemove,
    required this.onSend,
    required this.sendTooltip,
    this.busy = false,
    this.chips = const [],
  });
  final TextEditingController controller;
  final String hint;
  final List<Attachment> attachments;
  final void Function(PickKind) onPick;
  final void Function(String id) onRemove;
  final VoidCallback? onSend; // null = nothing to send yet
  final String sendTooltip;
  final bool busy;
  final List<Widget> chips; // next to the paperclip

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    void send() => busy ? null : onSend?.call();
    return Container(
      decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): send,
                const SingleActivator(LogicalKeyboardKey.enter, control: true): send,
                const SingleActivator(LogicalKeyboardKey.enter, meta: true): send,
              },
              child: TextField(
                controller: controller,
                autofocus: true,
                minLines: 2,
                maxLines: 10,
                textInputAction: TextInputAction.newline,
                style: const TextStyle(fontSize: 14, height: 1.5),
                decoration: InputDecoration(
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: hint,
                  hintMaxLines: 3,
                  hintStyle: TextStyle(color: c.text3, fontSize: 14, height: 1.5),
                ),
              ),
            ),
            if (attachments.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final a in attachments) AttachmentChip(file: a, onRemove: () => onRemove(a.id)),
                ]),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [_AttachMenu(onPick: onPick), ...chips]),
            _SendButton(busy: busy, onPressed: onSend, tooltip: sendTooltip),
          ]),
        ),
      ]),
    );
  }
}

/// The paperclip: files to send with the request, and the two guided uploads.
class _AttachMenu extends StatelessWidget {
  const _AttachMenu({required this.onPick});
  final void Function(PickKind) onPick;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    PopupMenuItem<VoidCallback> item(IconData icon, String name, String detail, VoidCallback run) => PopupMenuItem(
          value: run,
          child: Row(children: [
            Icon(icon, size: 18, color: c.text2),
            const SizedBox(width: 12),
            Flexible(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: const TextStyle(fontSize: 13)),
                Text(detail, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: c.text3)),
              ]),
            ),
          ]),
        );
    return PopupMenuButton<VoidCallback>(
      tooltip: 'Attach files or photos',
      position: PopupMenuPosition.over,
      onSelected: (run) => run(),
      itemBuilder: (_) => [
        item(Icons.upload_file, 'Upload files', 'Any type', () => onPick(PickKind.any)),
        item(Icons.photo_library_outlined, 'Photos', 'PNG, JPG, WEBP', () => onPick(PickKind.images)),
        item(Icons.description_outlined, 'Documents', 'PDF, Word, Excel, PowerPoint, text', () => onPick(PickKind.documents)),
        const PopupMenuDivider(),
        item(Icons.add_photo_alternate_outlined, 'Rebuild a screenshot', 'Make a screen from a picture', () => context.go(Routes.screenshot)),
        item(Icons.find_in_page_outlined, 'Read an SRS / BRD', 'Find the screens in a document', () => context.go(Routes.srs)),
      ],
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(border: Border.all(color: c.line), shape: BoxShape.circle),
        child: Icon(Icons.attach_file, size: 16, color: c.text2),
      ),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.busy, required this.onPressed, required this.tooltip});
  final bool busy;
  final VoidCallback? onPressed;
  final String tooltip;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: busy ? null : onPressed,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(36),
        minimumSize: const Size.square(36),
        padding: EdgeInsets.zero,
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        disabledBackgroundColor: c.bg2,
        disabledForegroundColor: c.text3,
      ),
      icon: busy ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)) : const Icon(Icons.arrow_upward, size: 20),
    );
  }
}
