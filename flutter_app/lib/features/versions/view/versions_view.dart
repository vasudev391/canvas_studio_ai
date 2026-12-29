import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../chat/view/screens_loader.dart';
import '../../../core/network/api_client.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../../core/widgets/html_preview.dart';
import '../../workspace/view_model/workspace_view_model.dart';

/// Revision table and side-by-side compare. Restoring adds a new revision.
class VersionsView extends ConsumerStatefulWidget {
  const VersionsView({super.key, required this.chatId});
  final String chatId;
  @override
  ConsumerState<VersionsView> createState() => _VersionsViewState();
}

class _VersionsViewState extends ConsumerState<VersionsView> {
  String? left;
  String? right;
  bool overlay = false;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    if (chat == null) return const NoChat();
    if (chat.revisions.isEmpty) {
      return Center(child: StudioButton(label: 'Nothing generated yet — back to the chat', onPressed: () => context.go(Routes.chat(widget.chatId))));
    }
    final revs = chat.revisions;
    final main = revs.where((r) => !r.alternative).toList();
    final r = revs.firstWhere((x) => x.id == right, orElse: () => revs.last);
    final l = revs.firstWhere((x) => x.id == left, orElse: () => main.length > 1 ? main[main.length - 2] : revs.first);

    final table = Container(
      color: c.bg1,
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Expanded(child: Text('Revision table', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
          StudioButton(label: 'Workspace', icon: Icons.arrow_back, dense: true, kind: BtnKind.ghost, onPressed: () => context.go(Routes.chat(widget.chatId))),
        ]),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(border: Border.all(color: c.lineStrong)),
          child: Column(children: [
            for (final x in revs.reversed)
              _RevRow(
                rev: x,
                current: x.id == revs.last.id,
                isLeft: x.id == l.id,
                isRight: x.id == r.id,
                onLeft: () => setState(() => left = x.id),
                onRight: () => setState(() => right = x.id),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        Text('Every generation is kept. Restoring makes a new revision, so nothing is lost. Tap A/B to choose what to compare.', style: TextStyle(fontSize: 12, height: 1.5, color: c.text3)),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, children: [
          StudioButton(
            label: 'Restore REV ${l.id}',
            onPressed: ref.watch(workspaceViewModelProvider(widget.chatId).select((s) => s.generating)) ? null : () async {
              try {
                final done = await ref.read(workspaceViewModelProvider(widget.chatId).notifier).restore(l.id);
                if (context.mounted) showStudioSnack(context, done ? 'Restored REV ${l.id} as a new revision' : 'Wait until the screen being made is finished.');
              } catch (e) {
                if (context.mounted) showStudioSnack(context, e is ApiException ? e.message : 'That didn’t work: $e');
              }
            },
          ),
          StudioButton(label: 'Open REV ${l.id} in workspace', kind: BtnKind.ghost, onPressed: () {
            ref.read(workspaceViewModelProvider(widget.chatId).notifier).viewRevision(l.id);
            context.go(Routes.chat(widget.chatId));
          }),
        ]),
      ]),
    );

    final compare = Column(children: [
      Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(color: c.sheet, border: Border(bottom: BorderSide(color: c.line))),
        child: Row(children: [
          Segmented<bool>(values: const [false, true], selected: overlay, label: (v) => v ? 'Overlay' : 'Side by side', onChanged: (v) => setState(() => overlay = v)),
          const SizedBox(width: 12),
          Flexible(child: Text('Comparing ${l.id} → ${r.id}', overflow: TextOverflow.ellipsis, style: mono(context, color: c.text3))),
        ]),
      ),
      Expanded(
        child: DraftingGrid(
          child: LayoutBuilder(builder: (context, box) {
            final h = (box.maxHeight - 80).clamp(300.0, 620.0);
            Widget phone(Revision x, Color col, {double opacity = 1}) => Opacity(
                  opacity: opacity,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('REV ${x.id} · ${timeAgo(x.time)}', style: mono(context, color: col)),
                    const SizedBox(height: 10),
                    Container(
                      width: h * 0.5,
                      height: h,
                      decoration: BoxDecoration(border: Border.all(color: const Color(0xFF23272D), width: 6), borderRadius: BorderRadius.circular(24)),
                      clipBehavior: Clip.antiAlias,
                      child: FittedBox(
                        child: SizedBox(width: 360, height: 720, child: ScreensLoader(chatId: widget.chatId, child: HtmlPreview(html: x.html))),
                      ),
                    ),
                  ]),
                );
            return Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: overlay
                    ? Stack(key: const ValueKey('o'), alignment: Alignment.center, children: [phone(l, c.reference), phone(r, c.accent, opacity: 0.55)])
                    : SingleChildScrollView(
                        key: const ValueKey('s'),
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.all(20),
                        child: Row(children: [phone(l, c.reference), const SizedBox(width: 48), phone(r, c.accent)]),
                      ),
              ),
            );
          }),
        ),
      ),
    ]);

    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 900) return ListView(children: [table, SizedBox(height: 720, child: compare)]);
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: 400, child: SingleChildScrollView(child: table)),
        VerticalDivider(color: c.line, width: 1),
        Expanded(child: compare),
      ]);
    });
  }
}

class _RevRow extends StatelessWidget {
  const _RevRow({required this.rev, required this.current, required this.isLeft, required this.isRight, required this.onLeft, required this.onRight});
  final Revision rev;
  final bool current;
  final bool isLeft;
  final bool isRight;
  final VoidCallback onLeft;
  final VoidCallback onRight;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    Widget pick(String label, bool on, Color col, VoidCallback tap) => Tooltip(
          message: 'Compare as $label',
          child: InkWell(
            onTap: tap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? col : Colors.transparent, border: Border.all(color: on ? col : c.line), borderRadius: BorderRadius.circular(4)),
              child: Text(label, style: mono(context, size: 11, color: on ? c.onAccent : c.text3)),
            ),
          ),
        );
    return Container(
      color: current ? c.accentTint : null,
      padding: const EdgeInsets.all(10),
      decoration: null,
      child: Row(children: [
        SizedBox(width: 34, child: Text(rev.id, style: mono(context, color: current ? c.accent : rev.alternative ? c.text3 : c.reference))),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(rev.note, style: TextStyle(fontSize: 12, color: rev.alternative ? c.text2 : c.text)),
            if (rev.diff.isNotEmpty) Text(rev.diff, style: mono(context, size: 11, color: c.text3)),
          ]),
        ),
        Text(current ? 'current' : timeAgo(rev.time), style: mono(context, size: 11, color: c.text3)),
        const SizedBox(width: 10),
        pick('A', isLeft, c.reference, onLeft),
        const SizedBox(width: 4),
        pick('B', isRight, c.accent, onRight),
      ]),
    );
  }
}
