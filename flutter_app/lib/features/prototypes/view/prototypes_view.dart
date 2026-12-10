import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../view_model/prototypes_view_model.dart';

/// Saved prototypes with a share panel (access + downloads).
class PrototypesView extends ConsumerWidget {
  const PrototypesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(prototypesViewModelProvider);
    return list.when(
      loading: () => const Padding(padding: EdgeInsets.all(40), child: SkeletonLines(count: 5, height: 24)),
      error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(prototypesViewModelProvider)),
      data: (items) {
        final sharingId = ref.watch(sharingIdProvider);
        final sharing = items.where((p) => p.id == sharingId).firstOrNull ?? items.firstOrNull;
        return LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 1000;
          final table = PageBody(children: [
            const PageHeading(kicker: 'Prototypes', title: 'Saved & shared'),
            const SizedBox(height: 20),
            for (final p in items)
              _ProtoRow(
                p: p,
                selected: wide && p.id == sharing?.id,
                onShare: () {
                  ref.read(sharingIdProvider.notifier).open(p.id);
                  if (!wide) _openSheet(context, p.id);
                },
              ),
          ]);
          if (!wide || sharing == null) return table;
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: table),
            SizedBox(width: 400, child: SharePanel(prototypeId: sharing.id)),
          ]);
        });
      },
    );
  }

  void _openSheet(BuildContext context, String id) {
    final c = StudioColors.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.bg1,
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(heightFactor: 0.85, child: SharePanel(prototypeId: id, inSheet: true)),
    );
  }
}

String _accessLabel(Prototype p) => switch (p.access) {
      Access.private => 'Private',
      Access.organisation => 'NJGroup',
      Access.people => '${p.people.length} people',
    };

class _ProtoRow extends ConsumerWidget {
  const _ProtoRow({required this.p, required this.selected, required this.onShare});
  final Prototype p;
  final bool selected;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final chats = ref.watch(chatsViewModelProvider).value ?? const <Chat>[];
    final chatId = chats.where((ch) => ch.projectId == p.projectId).firstOrNull?.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? c.accentTint : c.bg1,
          border: Border.all(color: selected ? c.accent.withAlpha(120) : c.line),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(children: [
          Container(width: 22, height: 38, decoration: BoxDecoration(border: Border.all(color: selected ? c.accent : c.lineStrong, width: 1.5), borderRadius: BorderRadius.circular(4))),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.name, style: const TextStyle(fontWeight: FontWeight.w500)),
              const SizedBox(height: 3),
              Text('◆ ${ref.watch(projectNameProvider(p.projectId))} · ${p.screens} screens · REV ${p.revision} · ${_accessLabel(p)} · ${timeAgo(p.updated)}',
                  overflow: TextOverflow.ellipsis, style: mono(context, size: 11, color: c.text3)),
            ]),
          ),
          if (chatId != null) StudioIconButton(icon: Icons.play_arrow_outlined, tooltip: 'Open prototype', onPressed: () => context.go(Routes.preview(chatId))),
          const SizedBox(width: 4),
          StudioButton(label: 'Share', dense: true, onPressed: onShare),
        ]),
      ),
    );
  }
}

class SharePanel extends ConsumerWidget {
  const SharePanel({super.key, required this.prototypeId, this.inSheet = false});
  final String prototypeId;
  final bool inSheet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final p = ref.watch(prototypesViewModelProvider).value?.where((x) => x.id == prototypeId).firstOrNull;
    if (p == null) return const SizedBox.shrink();
    final vm = ref.read(prototypesViewModelProvider.notifier);

    Widget option(Access a, String title, String sub, {Widget? extra}) {
      final on = p.access == a;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: InkWell(
          onTap: () => vm.setAccess(p.id, a),
          borderRadius: BorderRadius.circular(6),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: on ? c.accentTint : null, border: Border.all(color: on ? c.accent : c.line), borderRadius: BorderRadius.circular(6)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, size: 18, color: on ? c.accent : c.lineStrong),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title),
                  Text(sub, style: TextStyle(fontSize: 12, color: c.text3)),
                  if (extra != null) ...[const SizedBox(height: 8), extra],
                ]),
              ),
            ]),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(color: c.bg1, border: inSheet ? null : Border(left: BorderSide(color: c.line))),
      child: ListView(padding: const EdgeInsets.all(24), children: [
        const MonoLabel('Share'),
        const SizedBox(height: 6),
        Text('${p.name} · REV ${p.revision}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        const SizedBox(height: 18),
        const MonoLabel('Who can open it'),
        const SizedBox(height: 8),
        option(Access.private, 'Private', 'Only you'),
        option(Access.organisation, 'NJGroup organisation', 'Anyone signed in with NJGroup SSO'),
        option(
          Access.people,
          'Specific people',
          'Invite by company email',
          extra: p.people.isEmpty
              ? null
              : Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final person in p.people)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(12)),
                      child: Text('$person@', style: mono(context, size: 11)),
                    ),
                ]),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: Container(
              height: 38,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(color: c.bg2, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
              child: SelectableText(p.link, maxLines: 1, style: mono(context)),
            ),
          ),
          const SizedBox(width: 8),
          StudioButton(label: 'Copy link', kind: BtnKind.primary, onPressed: p.access == Access.private ? null : () {
            Clipboard.setData(ClipboardData(text: 'https://${p.link}'));
            showStudioSnack(context, 'Link copied');
          }),
        ]),
        if (p.access == Access.private) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Private prototypes have no link.', style: TextStyle(fontSize: 12, color: c.text3))),
        const SizedBox(height: 22),
        const MonoLabel('Download'),
        const SizedBox(height: 8),
        for (final d in [('Source code (.zip)', '${p.screens} screens'), ('Current screen (.dart)', 'one file'), ('Prototype package (.zip)', 'runs offline')])
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              // Backend: GET /api/prototypes/{id}/download?kind=...
              onTap: () => showStudioSnack(context, 'Preparing ${d.$1}…'),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
                child: Row(children: [
                  Icon(Icons.download_outlined, size: 16, color: c.text2),
                  const SizedBox(width: 10),
                  Expanded(child: Text(d.$1)),
                  Text(d.$2, style: mono(context, size: 11, color: c.text3)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}
