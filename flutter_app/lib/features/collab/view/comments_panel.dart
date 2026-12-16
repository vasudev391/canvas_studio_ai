import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../auth/view_model/session_view_model.dart';
import '../view_model/collab_view_models.dart';

// -------------------------------------------------------------- Pin draft

/// A spot on the preview chosen for the next comment. While [picking], the
/// preview waits for a tap instead of passing clicks to the screen.
class PinDraft {
  const PinDraft({this.picking = false, this.at});
  final bool picking;
  final Offset? at; // 0–1 of the preview's width and height
}

class PinDraftViewModel extends Notifier<PinDraft> {
  PinDraftViewModel(this.chatId);
  final String chatId;
  @override
  PinDraft build() => const PinDraft();
  void startPicking() => state = PinDraft(picking: true, at: state.at);
  void place(Offset at) => state = PinDraft(at: at);
  void clear() => state = const PinDraft();
}

final pinDraftProvider = NotifierProvider.autoDispose.family<PinDraftViewModel, PinDraft, String>(PinDraftViewModel.new);

/// Top-level comments numbered 1, 2, 3… in the order they were written.
/// The same number shows on the pin and in the list.
Map<String, int> commentNumbers(List<ChatComment> all) {
  var n = 0;
  return {for (final c in all) if (c.parentId == null) c.id: ++n};
}

/// Goes over the preview: numbered pins for this revision's open comments,
/// and, while placing a pin, a layer that catches the tap.
class CommentPinsLayer extends ConsumerWidget {
  const CommentPinsLayer({super.key, required this.chatId, required this.revisionId});
  final String chatId;
  final String? revisionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final all = ref.watch(commentsViewModelProvider(chatId)).value ?? const <ChatComment>[];
    final numbers = commentNumbers(all);
    final draft = ref.watch(pinDraftProvider(chatId));
    final pins = [for (final cm in all) if (cm.pinned && !cm.resolved && cm.parentId == null && cm.revision == revisionId) cm];

    return LayoutBuilder(builder: (context, box) {
      Widget dot(Offset at, Widget child, {Color? color}) => Positioned(
            left: at.dx * box.maxWidth - 13,
            top: at.dy * box.maxHeight - 13,
            child: Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color ?? c.accent,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 6, offset: Offset(0, 2))],
              ),
              child: child,
            ),
          );
      return Stack(children: [
        if (draft.picking)
          Positioned.fill(
            child: MouseRegion(
              cursor: SystemMouseCursors.precise,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => ref.read(pinDraftProvider(chatId).notifier).place(Offset(
                      (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
                      (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
                    )),
                child: ColoredBox(color: c.accent.withAlpha(26)),
              ),
            ),
          ),
        for (final p in pins)
          dot(Offset(p.x!, p.y!), Tooltip(message: '${p.authorName}: ${p.body}', child: Text('${numbers[p.id]}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)))),
        if (draft.at != null) dot(draft.at!, const Icon(Icons.add, size: 14, color: Colors.white), color: c.warning),
      ]);
    });
  }
}

// --------------------------------------------------------- Comments panel

enum _Filter { open, resolved, all }

/// Comment threads on a chat, with a box to add one. [revision] is the one
/// on screen: new comments are pinned to it.
class CommentsPanel extends ConsumerStatefulWidget {
  const CommentsPanel({super.key, required this.chatId, required this.revision, required this.permission, this.onTurnIntoPrompt});
  final String chatId;
  final String? revision;
  final SharePermission permission;

  /// Owner only: sends the open comments to the model as one request.
  final void Function(List<ChatComment> open)? onTurnIntoPrompt;

  @override
  ConsumerState<CommentsPanel> createState() => _CommentsPanelState();
}

class _CommentsPanelState extends ConsumerState<CommentsPanel> {
  final _body = TextEditingController();
  _Filter filter = _Filter.open;
  ChatComment? replyTo;
  bool sending = false;

  bool get _canComment => widget.permission != SharePermission.view;

  @override
  void initState() {
    super.initState();
    _body.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_body.text.trim().isEmpty || sending) return;
    setState(() => sending = true);
    final pin = ref.read(pinDraftProvider(widget.chatId)).at;
    final err = await ref.read(commentsViewModelProvider(widget.chatId).notifier).add(
          _body.text,
          revision: replyTo?.revision ?? widget.revision,
          parentId: replyTo?.id,
          x: replyTo == null ? pin?.dx : null,
          y: replyTo == null ? pin?.dy : null,
        );
    if (!mounted) return;
    setState(() => sending = false);
    if (err != null) {
      showStudioSnack(context, err);
      return;
    }
    _body.clear();
    ref.read(pinDraftProvider(widget.chatId).notifier).clear();
    setState(() {
      replyTo = null;
      if (filter == _Filter.resolved) filter = _Filter.open;
    });
  }

  Future<void> _act(Future<String?> f) async {
    final err = await f;
    if (err != null && mounted) showStudioSnack(context, err);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final me = ref.watch(sessionViewModelProvider.select((s) => s.user));
    final async = ref.watch(commentsViewModelProvider(widget.chatId));
    final vm = ref.read(commentsViewModelProvider(widget.chatId).notifier);
    final draft = ref.watch(pinDraftProvider(widget.chatId));
    final all = async.value ?? const <ChatComment>[];
    final numbers = commentNumbers(all);
    final tops = [for (final cm in all) if (cm.parentId == null) cm];
    final open = tops.where((cm) => !cm.resolved).toList();
    final shown = switch (filter) { _Filter.open => open, _Filter.resolved => [for (final cm in tops) if (cm.resolved) cm], _Filter.all => tops };
    final isOwner = widget.permission == SharePermission.owner;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Row(children: [
          Segmented<_Filter>(
            values: _Filter.values,
            selected: filter,
            label: (f) => switch (f) { _Filter.open => 'Open ${open.length}', _Filter.resolved => 'Resolved ${tops.length - open.length}', _Filter.all => 'All' },
            onChanged: (f) => setState(() => filter = f),
          ),
        ]),
      ),
      if (isOwner && widget.onTurnIntoPrompt != null && open.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: StudioButton(
            label: open.length == 1 ? 'Turn this comment into a prompt' : 'Turn ${open.length} open comments into a prompt',
            icon: Icons.auto_fix_high_outlined,
            kind: BtnKind.primary,
            expand: true,
            dense: true,
            onPressed: () => widget.onTurnIntoPrompt!(open),
          ),
        ),
      Divider(height: 1, color: c.line),
      Expanded(
        child: async.when(
          loading: () => const Padding(padding: EdgeInsets.all(16), child: SkeletonLines(count: 4)),
          error: (e, _) => Padding(padding: const EdgeInsets.all(12), child: ErrorPanel(error: e, onRetry: () => ref.invalidate(commentsViewModelProvider(widget.chatId)))),
          data: (_) => shown.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      switch (filter) {
                        _Filter.open => isOwner ? 'No open comments. Share this chat so colleagues can leave feedback.' : 'No open comments yet.',
                        _Filter.resolved => 'Nothing resolved yet.',
                        _Filter.all => 'No comments yet.',
                      },
                      textAlign: TextAlign.center,
                      style: TextStyle(color: c.text3, height: 1.5),
                    ),
                  ),
                )
              : ListView(padding: const EdgeInsets.all(12), children: [
                  for (final cm in shown)
                    _Thread(
                      comment: cm,
                      number: numbers[cm.id],
                      replies: [for (final r in all) if (r.parentId == cm.id) r],
                      meId: me?.id,
                      isOwner: isOwner,
                      onScreen: cm.revision == widget.revision,
                      onReply: _canComment ? () => setState(() => replyTo = cm) : null,
                      onResolve: (x, v) => _act(vm.setResolved(x.id, v)),
                      onDelete: (x) => _act(vm.delete(x.id)),
                    ),
                ]),
        ),
      ),
      if (_canComment)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (replyTo != null || draft.at != null || draft.picking)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  Icon(replyTo != null ? Icons.reply : Icons.place_outlined, size: 14, color: draft.picking ? c.warning : c.text3),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      replyTo != null
                          ? 'Replying to ${replyTo!.authorName}'
                          : draft.picking
                              ? 'Click the preview where this comment belongs'
                              : 'Pinned at ${(draft.at!.dx * 100).round()}% across, ${(draft.at!.dy * 100).round()}% down',
                      style: TextStyle(fontSize: 12, color: draft.picking ? c.warning : c.text2),
                    ),
                  ),
                  InkWell(
                    onTap: () => replyTo != null ? setState(() => replyTo = null) : ref.read(pinDraftProvider(widget.chatId).notifier).clear(),
                    child: Icon(Icons.close, size: 16, color: c.text3),
                  ),
                ]),
              ),
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter, control: true): _send,
                const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send,
              },
              child: TextField(
                controller: _body,
                minLines: 2,
                maxLines: 5,
                maxLength: 4000,
                decoration: InputDecoration(
                  hintText: replyTo != null ? 'Write a reply' : 'Leave feedback on REV ${widget.revision ?? '—'}',
                  counterText: '',
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              if (replyTo == null)
                StudioIconButton(
                  icon: Icons.place_outlined,
                  tooltip: 'Pin to a spot on the preview',
                  size: 30,
                  selected: draft.picking || draft.at != null,
                  onPressed: widget.revision == null ? null : ref.read(pinDraftProvider(widget.chatId).notifier).startPicking,
                ),
              const Spacer(),
              Text('Ctrl+Enter', style: mono(context, size: 10, color: c.text3)),
              const SizedBox(width: 10),
              StudioButton(label: replyTo == null ? 'Comment' : 'Reply', kind: BtnKind.primary, dense: true, busy: sending, onPressed: _body.text.trim().isEmpty ? null : _send),
            ]),
          ]),
        )
      else
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          child: Text('You can view this chat. Ask the owner for comment access to leave feedback.', style: TextStyle(fontSize: 12, color: c.text3)),
        ),
    ]);
  }
}

class _Thread extends StatelessWidget {
  const _Thread({
    required this.comment,
    required this.number,
    required this.replies,
    required this.meId,
    required this.isOwner,
    required this.onScreen,
    required this.onReply,
    required this.onResolve,
    required this.onDelete,
  });
  final ChatComment comment;
  final int? number;
  final List<ChatComment> replies;
  final String? meId;
  final bool isOwner;
  final bool onScreen;
  final VoidCallback? onReply;
  final void Function(ChatComment, bool) onResolve;
  final void Function(ChatComment) onDelete;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final cm = comment;
    final canResolve = isOwner || cm.authorId == meId;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: c.bg2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cm.resolved ? c.line : (onScreen ? c.accent.withAlpha(90) : c.line)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _CommentBody(
          comment: cm,
          number: number,
          showRevision: true,
          muted: cm.resolved,
          actions: [
            if (onReply != null && !cm.resolved) _Action('Reply', onReply!),
            if (canResolve) _Action(cm.resolved ? 'Reopen' : 'Resolve', () => onResolve(cm, !cm.resolved)),
            if (cm.authorId == meId) _Action('Delete', () => onDelete(cm), danger: true),
          ],
        ),
        for (final r in replies)
          Container(
            margin: const EdgeInsets.only(left: 28),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
            child: _CommentBody(comment: r, muted: cm.resolved, actions: [if (r.authorId == meId) _Action('Delete', () => onDelete(r), danger: true)]),
          ),
      ]),
    );
  }
}

class _Action {
  const _Action(this.label, this.onTap, {this.danger = false});
  final String label;
  final VoidCallback onTap;
  final bool danger;
}

class _CommentBody extends StatelessWidget {
  const _CommentBody({required this.comment, this.number, this.showRevision = false, this.muted = false, this.actions = const []});
  final ChatComment comment;
  final int? number;
  final bool showRevision;
  final bool muted;
  final List<_Action> actions;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final cm = comment;
    final initials = cm.authorName.split(' ').where((p) => p.isNotEmpty).map((p) => p[0]).take(2).join().toUpperCase();
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Initials(initials.isEmpty ? '?' : initials, size: 24),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(cm.authorName, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              Text(timeAgo(cm.created), style: mono(context, size: 10, color: c.text3)),
              if (showRevision && cm.revision != null) Text('REV ${cm.revision}', style: mono(context, size: 10, color: c.reference)),
              if (number != null && cm.pinned)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(8)),
                  child: Text('#$number', style: TextStyle(fontSize: 10, color: c.onAccent, fontWeight: FontWeight.w700)),
                ),
              if (cm.resolved && showRevision) Text('RESOLVED', style: mono(context, size: 10, color: c.success)),
            ]),
            const SizedBox(height: 4),
            SelectableText(cm.body, style: TextStyle(fontSize: 13, height: 1.45, color: muted ? c.text2 : c.text)),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 14, children: [
                for (final a in actions)
                  InkWell(onTap: a.onTap, child: Text(a.label, style: TextStyle(fontSize: 12, color: a.danger ? c.warning : c.text2))),
              ]),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// Owner: review the prompt made from open comments before sending it.
/// Returns the text to send and whether to mark those comments resolved.
Future<(String, bool)?> confirmCommentsPrompt(BuildContext context, List<ChatComment> open) async {
  final ctrl = TextEditingController(text: commentsToPrompt(open));
  var resolve = true;
  final result = await showDialog<(String, bool)>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(open.length == 1 ? 'Send this comment to the AI' : 'Send ${open.length} comments to the AI'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('This becomes one request in the chat. Edit it if you like.'),
            const SizedBox(height: 12),
            TextField(controller: ctrl, minLines: 5, maxLines: 12, style: const TextStyle(fontSize: 13, height: 1.5)),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: resolve,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Mark these comments resolved'),
              onChanged: (v) => setState(() => resolve = v ?? true),
            ),
          ]),
        ),
        actions: [
          StudioButton(label: 'Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(context)),
          StudioButton(label: 'Send to AI', kind: BtnKind.primary, onPressed: () => Navigator.pop(context, (ctrl.text, resolve))),
        ],
      ),
    ),
  );
  ctrl.dispose();
  return result;
}
