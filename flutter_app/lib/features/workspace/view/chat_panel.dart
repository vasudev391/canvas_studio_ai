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
import '../../../services/file_service.dart';
import '../../ai_model/view/model_picker.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../collab/view/comments_panel.dart';
import '../../collab/view_model/collab_view_models.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../view_model/workspace_view_model.dart';
import 'plan_card.dart';
import 'usage_meter.dart';

enum _Tab { chat, code, files, comments }

/// Right panel: AI chat (with files and the model picker), the HTML code,
/// every file in this chat, and colleagues' comments.
class ChatPanel extends ConsumerStatefulWidget {
  const ChatPanel({super.key, required this.chatId, this.onSent});
  final String chatId;
  final VoidCallback? onSent; // narrow layout jumps back to the preview
  @override
  ConsumerState<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends ConsumerState<ChatPanel> {
  _Tab tab = _Tab.chat;

  /// Sends open comments to the model as one request (after the owner checks it).
  Future<void> _commentsToPrompt(List<ChatComment> open) async {
    final r = await confirmCommentsPrompt(context, open);
    if (r == null || !mounted) return;
    final (text, resolve) = r;
    setState(() => tab = _Tab.chat);
    ref.read(workspaceViewModelProvider(widget.chatId).notifier).send(text);
    widget.onSent?.call();
    if (resolve) {
      final err = await ref.read(commentsViewModelProvider(widget.chatId).notifier).resolveAll(open.map((c) => c.id));
      if (err != null && mounted) showStudioSnack(context, err);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final openComments = ref.watch(openCommentsProvider(widget.chatId)).length;
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 200) return const SizedBox.shrink(); // mid-animation
      return Column(children: [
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
            if (widget.onSent == null) StudioIconButton(icon: Icons.keyboard_double_arrow_right, tooltip: 'Collapse chat panel', size: 30, onPressed: ref.read(previewSettingsProvider.notifier).toggleChatPanel),
          ]),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: switch (tab) {
              _Tab.chat => _ChatTab(key: const ValueKey('chat'), chatId: widget.chatId, onSent: widget.onSent),
              _Tab.code => _CodeTab(key: const ValueKey('code'), chatId: widget.chatId),
              _Tab.files => _FilesTab(key: const ValueKey('files'), chatId: widget.chatId),
              _Tab.comments => CommentsPanel(
                  key: const ValueKey('comments'),
                  chatId: widget.chatId,
                  revision: ref.watch(shownRevisionProvider(widget.chatId))?.id,
                  permission: SharePermission.owner,
                  onTurnIntoPrompt: _commentsToPrompt,
                ),
            },
          ),
        ),
      ]);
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
  const _ChatTab({super.key, required this.chatId, this.onSent});
  final String chatId;
  final VoidCallback? onSent;
  @override
  ConsumerState<_ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends ConsumerState<_ChatTab> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
    });
  }

  void _send() {
    final ws = ref.read(workspaceViewModelProvider(widget.chatId));
    if ((_input.text.trim().isEmpty && ws.attachments.isEmpty) || ws.generating) return;
    final text = _input.text;
    _input.clear();
    ref.read(workspaceViewModelProvider(widget.chatId).notifier).send(text);
    widget.onSent?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    final ws = ref.watch(workspaceViewModelProvider(widget.chatId));
    final vm = ref.read(workspaceViewModelProvider(widget.chatId).notifier);
    final llm = ref.watch(activeLlmProvider);
    if (chat == null) return const SizedBox.shrink();
    final msgs = chat.messages;
    final count = msgs.length + msgs.fold<int>(0, (n, m) => n + m.steps.length);
    if (count != _lastCount) {
      _lastCount = count;
      _scrollToEnd();
    }
    final hasImages = ws.attachments.any((a) => a.kind == AttachmentKind.image);

    return Column(children: [
      if (chat.styleRemoved)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          color: c.warning.withAlpha(30),
          child: Text('The shared style this chat used was deleted. New requests use no reference.', style: TextStyle(fontSize: 12, color: c.warning)),
        )
      else if (chat.styleId != null)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
          child: Text('◆ Style · ${chat.styleName}', overflow: TextOverflow.ellipsis, style: mono(context, size: 11, color: c.reference)),
        ),
      Expanded(
        child: msgs.isEmpty
            ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('Describe a screen, or attach a screenshot or document.', textAlign: TextAlign.center, style: TextStyle(color: c.text3, height: 1.5))))
            : ListView.separated(
                controller: _scroll,
                padding: const EdgeInsets.all(16),
                itemCount: msgs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 16),
                itemBuilder: (context, i) => _MessageView(chatId: widget.chatId, index: i, msg: msgs[i], received: i == msgs.length - 1 ? ws.received : 0),
              ),
      ),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
                          child: Text('${llm.name} is not set to read images. Turn on “Reads images” in its settings if the model supports it.', style: TextStyle(fontSize: 11, color: c.warning)),
                        ),
                    ]),
                  ),
          ),
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter): _send,
              const SingleActivator(LogicalKeyboardKey.enter, control: true): _send,
              const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send,
            },
            child: TextField(
              controller: _input,
              minLines: 2,
              maxLines: 6,
              textInputAction: TextInputAction.newline,
              style: const TextStyle(fontSize: 13, height: 1.45),
              decoration: InputDecoration(
                labelText: chat.revisions.isEmpty ? 'Describe the screen' : 'Ask for a change',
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
                  enabled: !ws.picking,
                  onSelected: (k) => vm.pickFiles(kind: k),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: PickKind.images, child: Row(children: [Icon(Icons.image_outlined, size: 16), SizedBox(width: 10), Text('Image or screenshot')])),
                    PopupMenuItem(value: PickKind.documents, child: Row(children: [Icon(Icons.description_outlined, size: 16), SizedBox(width: 10), Text('Document (PDF, Word, Excel…)')])),
                    PopupMenuItem(value: PickKind.any, child: Row(children: [Icon(Icons.attach_file, size: 16), SizedBox(width: 10), Text('Any file')])),
                  ],
                  child: Container(
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(15)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      ws.picking ? SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.5, color: c.accent)) : Icon(Icons.attach_file, size: 14, color: c.text2),
                      const SizedBox(width: 4),
                      Text('Attach', style: TextStyle(fontSize: 12, color: c.text2)),
                    ]),
                  ),
                ),
                const ModelPickerChip(),
                _PlanFirstChip(chatId: widget.chatId),
                const UsageMeter(),
                _Chip(label: ref.watch(projectNameProvider(chat.projectId)), reference: chat.projectId != null, onTap: () => chat.projectId == null ? context.go(Routes.projects) : context.go(Routes.analysis(chat.projectId!))),
              ]),
            ),
            const SizedBox(width: 8),
            StudioButton(
              label: vm.needsPlan(chat, ws.attachments) ? 'Plan' : 'Send',
              kind: BtnKind.primary,
              dense: true,
              busy: ws.generating,
              onPressed: _input.text.trim().isEmpty && ws.attachments.isEmpty ? null : _send,
              tooltip: vm.needsPlan(chat, ws.attachments)
                  ? 'Get a plan and questions first; nothing is built until you approve · Enter to send'
                  : 'Enter to send · Shift+Enter for a new line',
            ),
          ]),
        ]),
      ),
    ]);
  }
}

/// Plan first on/off. Rebuilds the composer's button label when switched.
class _PlanFirstChip extends ConsumerWidget {
  const _PlanFirstChip({required this.chatId});
  final String chatId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final on = ref.watch(planFirstProvider);
    return Tooltip(
      message: on
          ? 'On: the first request and any request with files gets a summary and questions; nothing is built until you approve.'
          : 'Off: every request builds straight away.',
      child: InkWell(
        onTap: () => ref.read(planFirstProvider.notifier).set(!on),
        borderRadius: BorderRadius.circular(15),
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(border: Border.all(color: on ? c.accent.withAlpha(120) : c.line), borderRadius: BorderRadius.circular(15)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(on ? Icons.fact_check_outlined : Icons.bolt_outlined, size: 14, color: on ? c.accent : c.text2),
            const SizedBox(width: 5),
            Text(on ? 'Plan first' : 'Build at once', style: TextStyle(fontSize: 12, color: on ? c.text : c.text2)),
          ]),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, this.icon, this.onTap, this.reference = false});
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

class _MessageView extends ConsumerWidget {
  const _MessageView({required this.chatId, required this.index, required this.msg, required this.received});
  final String chatId;
  final int index;
  final ChatMessage msg;
  final int received;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final vm = ref.read(workspaceViewModelProvider(chatId).notifier);
    if (msg.sender == Sender.user) {
      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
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
          ]),
        ),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      builder: (context, t, child) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 6 * (1 - t)), child: child)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (msg.revision != null) MonoLabel('REV ${msg.revision}', color: c.reference),
        if (msg.pending) MonoLabel(received == 0 ? 'Working' : 'Receiving · ${(received / 1024).toStringAsFixed(1)} KB', color: c.accent),
        if (msg.error) MonoLabel('Error', color: c.accent),
        const SizedBox(height: 6),
        if (!msg.pending && msg.plan != null)
          PlanCard(key: ValueKey('plan-$index-${msg.plan!.status.name}'), chatId: chatId, index: index, plan: msg.plan!)
        else if (!msg.pending && msg.text.isNotEmpty)
          SelectableText(msg.text, style: TextStyle(height: 1.5, color: msg.error ? c.accent : null)),
        if (msg.steps.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final st in msg.steps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                SizedBox(
                  width: 16,
                  child: st.done ? Icon(Icons.check, size: 14, color: c.success) : SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: c.accent)),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(st.label, style: TextStyle(fontSize: 12, color: c.text2))),
              ]),
            ),
        ],
        if (!msg.pending && msg.revision != null) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            _Chip(label: 'View REV ${msg.revision}', onTap: () => vm.viewRevision(msg.revision)),
            _Chip(label: 'Compare', onTap: () => context.go(Routes.versions(chatId))),
            _Chip(label: 'Full screen', onTap: () => context.go(Routes.preview(chatId))),
          ]),
        ],
        if (msg.error) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, children: [
            _Chip(label: 'Check model settings', icon: Icons.tune, onTap: () => context.go(Routes.aiModels)),
          ]),
        ],
      ]),
    );
  }
}

// ---------------------------------------------------------------- Code tab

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
    final name = '${FileService.safeName(chat.title)}_rev_${rev.id}.html';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 0),
        child: Row(children: [
          Expanded(child: Text(name, style: mono(context, color: c.text), overflow: TextOverflow.ellipsis)),
          StudioIconButton(
            icon: Icons.copy,
            tooltip: 'Copy',
            size: 30,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: rev.html));
              showStudioSnack(context, 'HTML copied');
            },
          ),
          StudioIconButton(
            icon: Icons.download_outlined,
            tooltip: 'Download .html',
            size: 30,
            onPressed: () async {
              final ok = await ref.read(fileServiceProvider).saveText(fileName: name, text: rev.html, mime: 'text/html');
              if (ok && context.mounted) showStudioSnack(context, 'Saved $name');
            },
          ),
        ]),
      ),
      Expanded(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: c.bg0, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
          child: SingleChildScrollView(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(rev.html, style: mono(context, size: 12, color: c.text2).copyWith(height: 1.6)),
            ),
          ),
        ),
      ),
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
