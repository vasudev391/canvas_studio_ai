import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/di/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/attachment_chip.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../../services/file_drop.dart';
import '../../../services/file_service.dart';
import '../../../services/intake.dart';
import '../../../services/srs_check.dart';
import '../../ai_model/view/model_picker.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../chat/view/file_drop_area.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../collab/view/comments_panel.dart';
import '../../collab/view_model/collab_view_models.dart';
import '../../projects/view/reference_picker.dart';
import '../../settings/view_model/settings_view_model.dart';
import '../view_model/flutter_code_view_model.dart';
import '../view_model/notices_view_model.dart';
import '../view_model/workspace_view_model.dart';
import '../../../services/copy_text.dart';
import 'chat_text.dart';
import 'message_list.dart';
import 'plan_card.dart';
import 'srs_report_card.dart';
import 'usage_meter.dart';

enum _Tab { chat, code, files, comments }

/// Right panel: AI chat (with files and the model picker), the HTML code,
/// every file in this chat, and colleagues' comments.
class ChatPanel extends ConsumerStatefulWidget {
  const ChatPanel({super.key, required this.chatId, this.collapsible = true});
  final String chatId;
  final bool collapsible; // beside the preview, not instead of it
  @override
  ConsumerState<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends ConsumerState<ChatPanel> {
  _Tab tab = _Tab.chat;

  /// Shows the chat box, where the files now are.
  Future<List<String>> _dropped(List<DroppedFile> files) {
    setState(() => tab = _Tab.chat);
    return ref.read(workspaceViewModelProvider(widget.chatId).notifier).attach(files);
  }

  /// Sends open comments to the model as one request (after the owner checks it).
  Future<void> _commentsToPrompt(List<ChatComment> open) async {
    final r = await confirmCommentsPrompt(context, open);
    if (r == null || !mounted) return;
    final (text, resolve) = r;
    setState(() => tab = _Tab.chat);
    await ref.read(workspaceViewModelProvider(widget.chatId).notifier).sendComments(text, [for (final c in open) c.id], resolve: resolve);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final openComments = ref.watch(openCommentsProvider(widget.chatId)).length;
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 200) return const SizedBox.shrink(); // mid-animation
      return FileDropArea(onFiles: _dropped, child: Column(children: [
        Container(
          height: 44,
          padding: const EdgeInsets.only(left: 8, right: 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
          child: Row(children: [
            // Scrolls sideways if the panel is too narrow for every tab.
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final t in _Tab.values)
                    _TabButton(
                      label: switch (t) { _Tab.chat => 'Chat', _Tab.code => 'Code', _Tab.files => 'Files', _Tab.comments => openComments == 0 ? 'Comments' : 'Comments $openComments' },
                      on: tab == t,
                      onTap: () => setState(() => tab = t),
                    ),
                ]),
              ),
            ),
            if (widget.collapsible) StudioIconButton(icon: Icons.keyboard_double_arrow_right, tooltip: 'Collapse chat panel', size: 30, onPressed: ref.read(previewSettingsProvider.notifier).toggleChatPanel),
          ]),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: switch (tab) {
              _Tab.chat => _ChatTab(key: const ValueKey('chat'), chatId: widget.chatId),
              _Tab.code => _CodeTab(key: const ValueKey('code'), chatId: widget.chatId),
              _Tab.files => _FilesTab(key: const ValueKey('files'), chatId: widget.chatId),
              _Tab.comments => CommentsPanel(
                  key: const ValueKey('comments'),
                  chatId: widget.chatId,
                  revision: ref.watch(shownRevisionProvider(widget.chatId))?.id,
                  permission: SharePermission.owner,
                  onTurnIntoPrompt: ref.watch(workspaceViewModelProvider(widget.chatId).select((s) => s.generating)) ? null : _commentsToPrompt,
                ),
            },
          ),
        ),
      ]));
    });
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Semantics(
      selected: on,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? c.accent : Colors.transparent, width: 2))),
          child: Text(label, style: TextStyle(color: on ? c.text : c.text3)),
        ),
      ),
    );
  }
}

Future<void> _download(BuildContext context, WidgetRef ref, Attachment a) async {
  if (a.bytes == null) {
    showStudioSnack(context, 'This file was attached in an earlier session and isn’t kept on the device.');
    return;
  }
  final ok = await ref.read(fileServiceProvider).save(fileName: a.name, bytes: a.bytes!, mime: a.mime);
  if (ok && context.mounted) showStudioSnack(context, 'Saved ${a.name}');
}

// ---------------------------------------------------------------- Chat tab

class _ChatTab extends ConsumerStatefulWidget {
  const _ChatTab({super.key, required this.chatId});
  final String chatId;
  @override
  ConsumerState<_ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends ConsumerState<_ChatTab> with ChatBoxText {
  @override
  String get chatId => widget.chatId;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    final ws = ref.watch(workspaceViewModelProvider(widget.chatId));
    final vm = ref.read(workspaceViewModelProvider(widget.chatId).notifier);
    final llm = ref.watch(activeLlmProvider);
    if (chat == null) return const SizedBox.shrink();
    final msgs = chat.messages;
    watchEditing();
    final hasImages = ws.attachments.any((a) => a.kind == AttachmentKind.image);

    return Column(children: [
      if (chat.styleRemoved)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          color: c.warning.withAlpha(30),
          child: Text('The shared style this chat used was deleted. New requests use no reference.', style: TextStyle(fontSize: 12, color: c.warning)),
        ),
      Expanded(
        child: msgs.isEmpty
            ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Describe a screen, or attach a screenshot or document.', textAlign: TextAlign.center, style: TextStyle(color: c.text3, height: 1.5))))
            : MessageList(
                count: msgs.length,
                working: ws.generating,
                padding: const EdgeInsets.all(16),
                itemBuilder: (context, i) => Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : 16),
                  child: MessageView(chatId: widget.chatId, index: i, msg: msgs[i], received: i == msgs.length - 1 ? ws.received : 0),
                ),
              ),
      ),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          EditingNotice(chatId: widget.chatId),
          PickedNotice(chatId: widget.chatId),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            alignment: Alignment.topCenter,
            child: ws.attachments.isEmpty
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Wrap(spacing: 6, runSpacing: 6, children: [for (final a in ws.attachments) AttachmentChip(file: a, dense: true, onRemove: () => vm.removeAttachment(a.id))]),
                      if (hasImages && llm != null && !llm.vision)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('${llm.name} is not set to read images. Turn on “Reads images” in its settings if the model supports it.', style: TextStyle(fontSize: 12, color: c.warning)),
                        ),
                    ]),
                  ),
          ),
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter): sendInput,
              const SingleActivator(LogicalKeyboardKey.enter, control: true): sendInput,
              const SingleActivator(LogicalKeyboardKey.enter, meta: true): sendInput,
            },
            child: TextField(
              controller: input,
              focusNode: inputFocus,
              minLines: 2,
              maxLines: 6,
              textInputAction: TextInputAction.newline,
              style: const TextStyle(fontSize: 13, height: 1.45),
              decoration: InputDecoration(
                labelText: chat.revisions.isEmpty ? 'Describe the screen' : ws.part != null ? 'Change this part' : 'Ask for a change',
                hintText: chat.revisions.isEmpty ? 'e.g. A login screen with mobile number and OTP' : 'e.g. Make the summary a card with a gradient',
                alignLabelWithHint: true,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                PopupMenuButton<PickKind>(
                  tooltip: 'Attach files',
                  onSelected: pickInto,
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: PickKind.images, child: Row(children: [Icon(Icons.image_outlined, size: 16), SizedBox(width: 10), Text('Image or screenshot')])),
                    PopupMenuItem(value: PickKind.documents, child: Row(children: [Icon(Icons.description_outlined, size: 16), SizedBox(width: 10), Text('Document (PDF, Word, Excel…)')])),
                    PopupMenuItem(value: PickKind.any, child: Row(children: [Icon(Icons.attach_file, size: 16), SizedBox(width: 10), Text('Any file')])),
                    PopupMenuItem(value: PickKind.zip, child: Row(children: [Icon(Icons.folder_zip_outlined, size: 16), SizedBox(width: 10), Text('Flutter project (.zip)')])),
                  ],
                  child: Container(
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(15)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.attach_file, size: 14, color: c.text2),
                      const SizedBox(width: 4),
                      Text('Attach', style: TextStyle(fontSize: 12, color: c.text2)),
                    ]),
                  ),
                ),
                ReferencePicker(chatId: widget.chatId),
                const ModelPickerChip(),
                const UsageMeter(),
              ]),
            ),
            const SizedBox(width: 8),
            if (ws.generating)
              StudioButton(label: 'Stop', icon: Icons.stop_rounded, dense: true, busy: ws.stopping, onPressed: ws.stopping ? null : vm.stop, tooltip: ws.stopping ? 'Stopping…' : 'Stop')
            else
              StudioButton(
                label: 'Send',
                kind: BtnKind.primary,
                dense: true,
                onPressed: vm.readingFiles || input.text.trim().isEmpty && ws.attachments.isEmpty && !ws.editing ? null : sendInput,
                tooltip: vm.readingFiles
                    ? 'Your files are still being read'
                    : chat.revisions.isEmpty
                        ? 'I check the request and ask first; nothing is built until you say yes · Enter to send'
                        : 'Enter to send · Shift+Enter for a new line',
              ),
          ]),
        ]),
      ),
    ]);
  }
}

/// Copies a message, and says so for a moment.
class CopyButton extends StatefulWidget {
  const CopyButton(this.text, {super.key});
  final String text;
  @override
  State<CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<CopyButton> {
  Timer? _copied;

  @override
  void dispose() {
    _copied?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    try {
      await copyText(widget.text);
    } catch (_) {
      if (mounted) showStudioSnack(context, 'The browser didn’t allow copying. Select the text and press Ctrl+C.');
      return;
    }
    if (!mounted) return;
    _copied?.cancel();
    setState(() => _copied = Timer(const Duration(seconds: 2), () => mounted ? setState(() => _copied = null) : null));
  }

  @override
  Widget build(BuildContext context) => StudioIconButton(icon: _copied == null ? Icons.copy : Icons.check, tooltip: _copied == null ? 'Copy' : 'Copied', size: 26, onPressed: _copy);
}

class PanelChip extends StatelessWidget {
  const PanelChip({super.key, required this.label, this.icon, this.onTap, this.reference = false});
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool reference;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final col = reference ? c.reference : c.text2;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(border: Border.all(color: reference ? c.reference.withAlpha(90) : c.line), borderRadius: BorderRadius.circular(15)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (reference) ...[const Diamond(size: 6), const SizedBox(width: 6)],
          if (icon != null) ...[Icon(icon, size: 14, color: col), const SizedBox(width: 5)],
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 150), child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: col))),
        ]),
      ),
    );
  }
}

/// One message. [talking]: on the conversation page, where there is more room
/// and the checks behind an answer aren't worth keeping.
class MessageView extends ConsumerWidget {
  const MessageView({super.key, required this.chatId, required this.index, required this.msg, required this.received, this.talking = false});
  final String chatId;
  final int index;
  final ChatMessage msg;
  final int received;
  final bool talking;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final vm = ref.read(workspaceViewModelProvider(chatId).notifier);
    if (msg.sender == Sender.user) {
      final free = !ref.watch(workspaceViewModelProvider(chatId).select((s) => s.generating || s.editing));
      final (canResend, canEdit) = ref.watch(chatByIdProvider(chatId).select((c) => c == null ? (false, false) : (index == c.messages.length - 2 && canRetry(c.messages), index == lastEditable(c.messages))));
      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: talking ? 640 : 300),
          child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (msg.attachments.isNotEmpty) ...[
              Wrap(alignment: WrapAlignment.end, spacing: 6, runSpacing: 6, children: [
                for (final a in msg.attachments) AttachmentChip(file: a, dense: true, onDownload: () => _download(context, ref, a)),
              ]),
              const SizedBox(height: 6),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(color: c.bg2, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
              child: SelectableText(msg.text, style: const TextStyle(height: 1.5)),
            ),
            const SizedBox(height: 4),
            Wrap(spacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (canResend && free) PanelChip(label: 'Resend', icon: Icons.refresh, onTap: vm.retry),
              if (canEdit && free) StudioIconButton(icon: Icons.edit_outlined, tooltip: 'Edit this message', size: 26, onPressed: vm.startEdit),
              CopyButton(msg.text),
            ]),
          ]),
        ),
      );
    }
    final stopped = msg.error && wasStopped(msg.text);
    final report = msg.pending || msg.error ? null : SrsReport.parse(msg.text);
    // On the answer that made the newest screens.
    final newest = msg.revision != null &&
        !ref.watch(workspaceViewModelProvider(chatId).select((s) => s.generating)) &&
        ref.watch(chatByIdProvider(chatId).select((c) => c?.current?.id == msg.revision));
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      builder: (context, t, child) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 6 * (1 - t)), child: child)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (msg.revision != null) MonoLabel('REV ${msg.revision}', color: c.reference),
        if (msg.pending) MonoLabel(received == 0 ? (talking ? 'Thinking' : 'Working') : 'Receiving · ${(received / 1024).toStringAsFixed(1)} KB', color: c.accent),
        if (msg.error) stopped ? const MonoLabel('Stopped') : MonoLabel('Error', color: c.accent),
        const SizedBox(height: 6),
        if (!msg.pending && msg.plan != null)
          PlanCard(key: ValueKey('plan-$index-${msg.plan!.status.name}'), chatId: chatId, index: index, plan: msg.plan!)
        else if (report != null)
          SrsReportCard(chatId: chatId, report: report)
        else if (!msg.pending && msg.text.isNotEmpty)
          msg.error ? SelectableText(msg.text, style: TextStyle(height: 1.5, color: stopped ? c.text2 : c.accent)) : ChatText(msg.text),
        if (msg.steps.isNotEmpty && (!talking || msg.pending)) ...[
          const SizedBox(height: 8),
          for (final st in msg.steps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                SizedBox(
                  width: 16,
                  child: st.done
                      ? Icon(Icons.check, size: 14, color: c.success)
                      : st.waiting
                          ? Icon(Icons.circle_outlined, size: 12, color: c.text3)
                          : SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: c.accent)),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(st.label, style: TextStyle(fontSize: 12, color: st.waiting ? c.text3 : c.text2))),
                if (st.waiting) Text('waiting', style: TextStyle(fontSize: 11, color: c.text3)),
              ]),
            ),
        ],
        if (!msg.pending && msg.revision != null) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (msg.text.contains('\nDesign check: ') && msg.text.contains(', nearest ') && newest)
              PanelChip(label: 'Use the design’s values', icon: Icons.auto_fix_high, onTap: vm.fixDesign),
            if (newest && !ref.read(authRepositoryProvider).isLocal && ref.watch(chatByIdProvider(chatId).select((c) => c != null && WorkspaceViewModel.canCheck(c))))
              PanelChip(label: 'Check requirements', icon: Icons.fact_check_outlined, onTap: vm.checkRequirements),
            PanelChip(label: 'View REV ${msg.revision}', onTap: () => vm.viewRevision(msg.revision)),
            PanelChip(label: 'Compare', onTap: () => context.go(Routes.versions(chatId))),
            PanelChip(label: 'Full screen', onTap: () => context.go(Routes.preview(chatId))),
          ]),
        ],
        if (msg.error && !stopped) ...[
          const SizedBox(height: 10),
          PanelChip(label: 'Check model settings', icon: Icons.tune, onTap: () => context.go(Routes.aiModels)),
        ],
        if (!msg.pending && msg.text.isNotEmpty) ...[const SizedBox(height: 4), CopyButton(msg.plan?.toText() ?? msg.text)],
        _HowItEnded(chatId: chatId, index: index),
      ]),
    );
  }
}

/// Under the newest answer: is it finished, or is it my turn, and what now.
class _HowItEnded extends ConsumerWidget {
  const _HowItEnded({required this.chatId, required this.index});
  final String chatId;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final last = ref.watch(chatByIdProvider(chatId).select((c) => c != null && index == c.messages.length - 1 ? c.messages.last : null));
    final outcome = last == null || ref.watch(workspaceViewModelProvider(chatId).select((s) => s.generating)) ? null : outcomeOf([last]);
    if (outcome == null) return const SizedBox.shrink();
    final c = StudioColors.of(context);
    final vm = ref.read(workspaceViewModelProvider(chatId).notifier);
    final (icon, color, text) = switch (outcome) {
      ChatOutcome.done => (Icons.check_circle_outline, c.success, last!.revision == null ? 'Finished.' : 'Finished. REV ${last.revision} is ready.'),
      ChatOutcome.yourTurn => (Icons.reply, c.warning, switch (last!.plan) {
          null => 'Your turn. The AI has answered.',
          final p when p.questions.isNotEmpty => 'Your turn. Answer above, or press ${p.startLabel}.',
          final p => 'Your turn. Press ${p.startLabel}, or say what to change.',
        }),
      ChatOutcome.failed => (Icons.error_outline, c.accent, 'It didn’t work. Press Resend to try again.'),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(
          liveRegion: true,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
          ]),
        ),
        if (outcome != ChatOutcome.failed) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (outcome == ChatOutcome.done) ...[
              PanelChip(label: 'Ask for a change', icon: Icons.edit_outlined, onTap: vm.writeNext),
              PanelChip(label: 'Add another screen', icon: Icons.add, onTap: () => vm.writeNext('Add a screen for ')),
            ] else
              PanelChip(label: last!.plan == null ? 'Write an answer' : 'Change the plan', icon: Icons.edit_outlined, onTap: vm.writeNext),
          ]),
        ],
      ]),
    );
  }
}

// ---------------------------------------------------------------- Code tab

/// The code of the screen on the canvas, in the chosen language. The screen
/// itself is HTML; its Flutter code is made from it when asked.
class _CodeTab extends ConsumerWidget {
  const _CodeTab({super.key, required this.chatId});
  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final chat = ref.watch(chatByIdProvider(chatId));
    final rev = ref.watch(shownRevisionProvider(chatId));
    if (chat == null || rev == null) {
      return Center(child: Text('No code yet.', style: TextStyle(color: c.text3)));
    }
    final language = ref.watch(settingsViewModelProvider.select((s) => s.codeLanguage));
    final picker = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 0),
      child: Row(children: [
        Text('Language', style: TextStyle(fontSize: 12, color: c.text3)),
        const SizedBox(width: 10),
        Segmented<CodeLanguage>(
          key: const Key('code-language-tabs'),
          values: CodeLanguage.values,
          selected: language,
          label: (l) => l.label,
          onChanged: ref.read(settingsViewModelProvider.notifier).setCodeLanguage,
        ),
      ]),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      picker,
      Expanded(
        child: switch (language) {
          CodeLanguage.html => _CodeView(name: '${FileService.safeName(chat.title)}_rev_${rev.id}.html', code: rev.html, mime: 'text/html', what: 'HTML'),
          CodeLanguage.flutter => _FlutterCode(chatId: chatId, revision: rev),
        },
      ),
    ]);
  }
}

/// A file name with Copy and Download, and the code under it.
class _CodeView extends ConsumerWidget {
  const _CodeView({required this.name, required this.code, required this.mime, required this.what, this.actions = const [], this.about});
  final String name;
  final String code;
  final String mime;
  final String what; // HTML, Flutter code
  final List<Widget> actions;
  final String? about; // a line under the name

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final ext = name.substring(name.lastIndexOf('.'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 0),
        child: Row(children: [
          Expanded(child: Text(name, style: mono(context, color: c.text), overflow: TextOverflow.ellipsis)),
          ...actions,
          StudioIconButton(
            icon: Icons.copy,
            tooltip: 'Copy',
            size: 30,
            onPressed: () {
              copyText(code);
              showStudioSnack(context, '$what copied');
            },
          ),
          StudioIconButton(
            icon: Icons.download_outlined,
            tooltip: 'Download $ext',
            size: 30,
            onPressed: () async {
              final ok = await ref.read(fileServiceProvider).saveText(fileName: name, text: code, mime: mime);
              if (ok && context.mounted) showStudioSnack(context, 'Saved $name');
            },
          ),
        ]),
      ),
      if (about != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 12, 0),
          child: Text(about!, style: TextStyle(fontSize: 12, height: 1.4, color: c.text3)),
        ),
      Expanded(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: c.bg0, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
          child: SingleChildScrollView(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(code, style: mono(context, size: 12, color: c.text2).copyWith(height: 1.6)),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// The Flutter code of the screen on the canvas: made once when asked, then
/// shown like the HTML.
class _FlutterCode extends ConsumerWidget {
  const _FlutterCode({required this.chatId, required this.revision});
  final String chatId;
  final Revision revision;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final st = ref.watch(flutterCodeViewModelProvider(chatId));
    final vm = ref.read(flutterCodeViewModelProvider(chatId).notifier);
    final busy = ref.watch(workspaceViewModelProvider(chatId).select((s) => s.generating));
    final local = ref.watch(dataSourceProvider).isLocal;
    final code = vm.codeOf(revision);
    final making = st.making == revision.id;
    final error = st.errors[revision.id];

    if (code != null && !making) {
      return _CodeView(
        name: code.fileName,
        code: code.code,
        mime: 'text/x-dart',
        what: 'Flutter code',
        about: 'Made from the HTML of REV ${revision.id}${code.model.isEmpty ? '' : ' by ${code.model}'}. Check it in your project: the preview shows the HTML.',
        actions: [
          StudioIconButton(
            key: const Key('flutter-again'),
            icon: Icons.refresh,
            tooltip: 'Make the Flutter code again',
            size: 30,
            onPressed: busy || st.making != null ? null : () => vm.make(revision),
          ),
        ],
      );
    }

    return ListView(padding: const EdgeInsets.all(16), children: [
      Text('Flutter code of REV ${revision.id}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
      Text(
        'The AI writes one Dart file with the same texts, colours and layout as this screen, with a main() so it runs on its own. '
        'The preview keeps showing the HTML; run the file in your Flutter project to see it.',
        style: TextStyle(fontSize: 12, height: 1.5, color: c.text2),
      ),
      const SizedBox(height: 14),
      if (making) ...[
        Row(children: [
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Expanded(child: Text('Writing the Flutter code of REV ${revision.id}…', style: TextStyle(fontSize: 13, color: c.text2))),
          if (!local) StudioButton(label: 'Stop', icon: Icons.stop, dense: true, kind: BtnKind.ghost, onPressed: vm.stop),
        ]),
      ] else
        Align(
          alignment: Alignment.centerLeft,
          child: StudioButton(
            key: const Key('make-flutter'),
            label: error == null ? 'Make Flutter code' : 'Try again',
            icon: Icons.flutter_dash,
            kind: BtnKind.primary,
            dense: true,
            tooltip: busy ? 'Wait until the answer in the chat is finished' : null,
            onPressed: busy || st.making != null ? null : () => vm.make(revision),
          ),
        ),
      if (error != null && !making) ...[
        const SizedBox(height: 12),
        Semantics(liveRegion: true, child: Text(error, style: TextStyle(fontSize: 12, height: 1.5, color: c.warning))),
      ],
    ]);
  }
}

// --------------------------------------------------------------- Files tab

class _FilesTab extends ConsumerWidget {
  const _FilesTab({super.key, required this.chatId});
  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final chat = ref.watch(chatByIdProvider(chatId));
    if (chat == null) return const SizedBox.shrink();
    final uploads = [for (final m in chat.messages) ...m.attachments];
    final files = ref.read(fileServiceProvider);
    return ListView(padding: const EdgeInsets.all(16), children: [
      const MonoLabel('Generated screens'),
      const SizedBox(height: 8),
      if (chat.revisions.isEmpty) Text('Nothing generated yet.', style: TextStyle(fontSize: 12, color: c.text3)),
      for (final r in chat.revisions.reversed)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Icon(Icons.code, color: c.text2),
          title: Text('REV ${r.id} · ${r.note}', overflow: TextOverflow.ellipsis),
          subtitle: Text(r.diff, style: mono(context, size: 11, color: c.text3)),
          trailing: StudioIconButton(
            icon: Icons.download_outlined,
            tooltip: 'Download REV ${r.id}',
            size: 30,
            onPressed: () => files.saveText(fileName: '${FileService.safeName(chat.title)}_rev_${r.id}.html', text: r.html, mime: 'text/html'),
          ),
        ),
      if (chat.revisions.length > 1) ...[
        const SizedBox(height: 6),
        Align(alignment: Alignment.centerLeft, child: StudioButton(label: 'Download all as .zip', icon: Icons.folder_zip_outlined, dense: true, onPressed: () => files.saveChatZip(chat))),
      ],
      const SizedBox(height: 22),
      const MonoLabel('Uploaded files'),
      const SizedBox(height: 8),
      if (uploads.isEmpty) Text('No files attached in this chat.', style: TextStyle(fontSize: 12, color: c.text3)),
      Wrap(spacing: 8, runSpacing: 8, children: [for (final a in uploads) AttachmentChip(file: a, onDownload: () => _download(context, ref, a))]),
    ]);
  }
}
