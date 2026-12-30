import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/html_preview.dart';
import '../../../data/models/models.dart';
import '../../workspace/view_model/workspace_view_model.dart';
import '../view_model/collab_view_models.dart';
import 'approval_button.dart';
import 'comments_panel.dart';

/// Chats colleagues shared with me.
class SharedWithMeView extends ConsumerWidget {
  const SharedWithMeView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final shared = ref.watch(sharedWithMeProvider);
    return PageBody(children: [
      const PageHeading(
        kicker: '◇ Shared with me',
        title: 'Shared with me',
        description: 'Screens colleagues asked you to look at. Leave comments where you can, or fork a copy to make your own version.',
      ),
      const SizedBox(height: 18),
      shared.when(
        loading: () => const SkeletonLines(count: 5, height: 20),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(sharedWithMeProvider)),
        data: (list) => list.isEmpty
            ? Panel(dashed: true, child: Text('Nothing shared with you yet. When a colleague shares a chat with your email, it appears here.', style: TextStyle(color: c.text3, height: 1.5)))
            : Container(
                decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
                child: Column(children: [
                  for (final (i, s) in list.indexed)
                    InkWell(
                      onTap: () => context.go(Routes.sharedChat(s.chat.id)),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: c.line))),
                        child: Row(children: [
                          Initials(s.ownerName.split(' ').where((p) => p.isNotEmpty).map((p) => p[0]).take(2).join().toUpperCase(), size: 30),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(s.chat.title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)),
                              const SizedBox(height: 2),
                              Text('from ${s.ownerName}${s.chat.styleName.isEmpty ? '' : ' · style ${s.chat.styleName}'}', style: TextStyle(fontSize: 12, color: c.text3), overflow: TextOverflow.ellipsis),
                            ]),
                          ),
                          _PermissionChip(s.permission),
                          const SizedBox(width: 16),
                          SizedBox(width: 70, child: Text(timeAgo(s.chat.updated), textAlign: TextAlign.right, style: mono(context, size: 11, color: c.text3))),
                        ]),
                      ),
                    ),
                ]),
              ),
      ),
    ]);
  }
}

class _PermissionChip extends StatelessWidget {
  const _PermissionChip(this.permission);
  final SharePermission permission;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final color = permission == SharePermission.view ? c.text3 : c.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(border: Border.all(color: color.withAlpha(140)), borderRadius: BorderRadius.circular(10)),
      child: Text(permission.label.toUpperCase(), style: mono(context, size: 10, color: color)),
    );
  }
}

enum _Pane { preview, comments }

/// A colleague's chat: its screens (any revision), comments, and Fork.
class SharedChatView extends ConsumerStatefulWidget {
  const SharedChatView({super.key, required this.chatId});
  final String chatId;
  @override
  ConsumerState<SharedChatView> createState() => _SharedChatViewState();
}

class _SharedChatViewState extends ConsumerState<SharedChatView> {
  String? revisionId; // null = latest
  _Pane pane = _Pane.preview;
  bool forking = false;

  Future<void> _fork(Revision rev) async {
    setState(() => forking = true);
    final (chat, err) = await forkChat(ref, widget.chatId, revision: rev.id);
    if (!mounted) return;
    setState(() => forking = false);
    if (err != null) {
      showStudioSnack(context, err);
    } else {
      showStudioSnack(context, 'Forked REV ${rev.id} into your chats');
      context.go(Routes.chat(chat!.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final async = ref.watch(sharedChatProvider(widget.chatId));
    return async.when(
      loading: () => const Center(child: SizedBox(width: 280, child: SkeletonLines(count: 6))),
      error: (e, _) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('This chat isn’t shared with you, or it was deleted.', style: TextStyle(color: c.text2)),
          const SizedBox(height: 12),
          StudioButton(label: 'Back to Shared with me', onPressed: () => context.go(Routes.shared)),
        ]),
      ),
      data: (shared) {
        final chat = shared.chat;
        final revs = chat.revisions;
        final shown = revisionId == null ? chat.current : revs.where((r) => r.id == revisionId).firstOrNull ?? chat.current;
        final header = _Header(
          shared: shared,
          shown: shown,
          forking: forking,
          onRevision: (id) => setState(() => revisionId = id == chat.current?.id ? null : id),
          onFork: shown == null ? null : () => _fork(shown),
        );
        final preview = _SharedPreview(chatId: chat.id, revision: shown);
        final comments = ColoredBox(color: c.bg1, child: CommentsPanel(chatId: chat.id, revision: shown?.id, permission: shared.permission));

        return LayoutBuilder(builder: (context, box) {
          if (box.maxWidth >= 900) {
            return Column(children: [
              header,
              Expanded(
                child: Row(children: [
                  Expanded(child: preview),
                  Container(width: box.maxWidth > 1300 ? 380 : 340, decoration: BoxDecoration(border: Border(left: BorderSide(color: c.line))), child: comments),
                ]),
              ),
            ]);
          }
          return Column(children: [
            header,
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: c.bg1, border: Border(bottom: BorderSide(color: c.line))),
              child: Row(children: [
                Segmented<_Pane>(values: _Pane.values, selected: pane, label: (p) => p == _Pane.preview ? 'Preview' : 'Comments', onChanged: (p) => setState(() => pane = p)),
              ]),
            ),
            Expanded(child: pane == _Pane.preview ? preview : comments),
          ]);
        });
      },
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({required this.shared, required this.shown, required this.forking, required this.onRevision, required this.onFork});
  final SharedChat shared;
  final Revision? shown;
  final bool forking;
  final ValueChanged<String> onRevision;
  final VoidCallback? onFork;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final chat = shared.chat;
    final latest = chat.current;
    final settings = ref.watch(previewSettingsProvider);
    return Container(
      decoration: BoxDecoration(color: c.sheet, border: Border(bottom: BorderSide(color: c.line))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(children: [
          StudioIconButton(icon: Icons.arrow_back, tooltip: 'Shared with me', size: 30, onPressed: () => context.go(Routes.shared)),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(chat.title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(shared.permission == SharePermission.owner ? 'Your chat' : 'from ${shared.ownerName}', style: TextStyle(fontSize: 12, color: c.text3)),
            ]),
          ),
          const SizedBox(width: 12),
          _PermissionChip(shared.permission),
          const SizedBox(width: 20),
          Segmented<PreviewDevice>(values: PreviewDevice.values, selected: settings.device, label: (d) => d.label, onChanged: ref.read(previewSettingsProvider.notifier).setDevice),
          const SizedBox(width: 12),
          if (shown != null)
            PopupMenuButton<String>(
              tooltip: 'Revisions',
              onSelected: onRevision,
              itemBuilder: (_) => [
                for (final r in chat.revisions.reversed)
                  PopupMenuItem(
                    value: r.id,
                    child: Row(children: [
                      SizedBox(width: 34, child: Text(r.id, style: mono(context, color: r.id == latest?.id ? c.accent : c.reference))),
                      Expanded(child: Text(r.note, overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 12),
                      Text(timeAgo(r.time), style: mono(context, size: 11, color: c.text3)),
                    ]),
                  ),
              ],
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(15)),
                child: Row(children: [
                  Text('REV ${shown!.id}', style: mono(context, color: shown!.id == latest?.id ? c.text : c.warning)),
                  const SizedBox(width: 4),
                  Icon(Icons.expand_more, size: 16, color: c.text3),
                ]),
              ),
            ),
          const SizedBox(width: 12),
          if (shown != null) ...[ApprovalButton(chatId: chat.id, revision: shown!.id, canApprove: shared.canComment), const SizedBox(width: 12)],
          if (shared.permission == SharePermission.owner)
            StudioButton(label: 'Open in my chats', dense: true, onPressed: () => context.go(Routes.chat(chat.id)))
          else
            StudioButton(
              label: shown == null ? 'Fork' : 'Fork REV ${shown!.id}',
              icon: Icons.call_split,
              kind: BtnKind.primary,
              dense: true,
              busy: forking,
              tooltip: 'Copy this screen into a new chat of your own',
              onPressed: onFork,
            ),
        ]),
      ),
    );
  }
}

/// The chosen revision in a device frame, with comment pins on top.
class _SharedPreview extends ConsumerWidget {
  const _SharedPreview({required this.chatId, required this.revision});
  final String chatId;
  final Revision? revision;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final device = ref.watch(previewSettingsProvider.select((s) => s.device));
    final size = device.size;
    if (revision == null) {
      return DraftingGrid(child: Center(child: Text('No screen has been generated in this chat yet.', style: TextStyle(color: c.text3))));
    }
    return DraftingGrid(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: FittedBox(
            child: Container(
              width: size.width,
              height: size.height,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(device == PreviewDevice.mobile ? 28 : 10),
                border: Border.all(color: const Color(0xFF23272D), width: 6),
                boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 30, offset: Offset(0, 12))],
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(children: [
                Positioned.fill(child: HtmlPreview(html: revision!.html)),
                Positioned.fill(child: CommentPinsLayer(chatId: chatId, revisionId: revision!.id)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
