import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../../prototypes/view_model/prototypes_view_model.dart';
import '../view_model/workspace_view_model.dart';
import 'generated_screen.dart';

/// Device size, zoom, undo, regenerate, revision picker and share.
class PreviewToolbar extends ConsumerWidget {
  const PreviewToolbar({super.key, required this.chatId});
  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final settings = ref.watch(previewSettingsProvider);
    final settingsVm = ref.read(previewSettingsProvider.notifier);
    final vm = ref.read(workspaceViewModelProvider(chatId).notifier);
    final generating = ref.watch(workspaceViewModelProvider(chatId).select((s) => s.generating));
    final chat = ref.watch(chatByIdProvider(chatId));
    final shown = ref.watch(shownRevisionProvider(chatId));
    final latest = chat?.current;

    return Container(
      height: 48,
      decoration: BoxDecoration(color: c.sheet, border: Border(bottom: BorderSide(color: c.line))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(children: [
          Segmented<PreviewDevice>(values: PreviewDevice.values, selected: settings.device, label: (d) => d.label, onChanged: settingsVm.setDevice),
          const SizedBox(width: 12),
          StudioIconButton(icon: Icons.remove, tooltip: 'Zoom out', size: 30, onPressed: () => settingsVm.setZoom(settings.zoom - 0.1)),
          SizedBox(width: 44, child: Text('${(settings.zoom * 100).round()}%', textAlign: TextAlign.center, style: mono(context))),
          StudioIconButton(icon: Icons.add, tooltip: 'Zoom in', size: 30, onPressed: () => settingsVm.setZoom(settings.zoom + 0.1)),
          StudioIconButton(icon: Icons.fit_screen_outlined, tooltip: 'Fit (100%)', size: 30, onPressed: () => settingsVm.setZoom(1)),
          StudioIconButton(icon: Icons.fullscreen, tooltip: 'Full-screen prototype', size: 30, onPressed: () => context.go(Routes.preview(chatId))),
          const SizedBox(width: 24),
          StudioButton(label: 'Undo', icon: Icons.undo, dense: true, kind: BtnKind.ghost, onPressed: generating ? null : vm.undo),
          const SizedBox(width: 6),
          StudioButton(label: 'Regenerate', icon: Icons.refresh, dense: true, kind: BtnKind.ghost, onPressed: generating || latest == null ? null : vm.regenerate),
          const SizedBox(width: 6),
          if (chat != null && shown != null)
            PopupMenuButton<String>(
              tooltip: 'Revisions',
              onSelected: (id) => id == '*' ? context.go(Routes.versions(chatId)) : vm.viewRevision(id == latest?.id ? null : id),
              itemBuilder: (_) => [
                for (final r in chat.revisions.reversed)
                  PopupMenuItem(
                    value: r.id,
                    child: Row(children: [
                      SizedBox(width: 28, child: Text(r.id, style: mono(context, color: r.id == latest?.id ? c.accent : c.reference))),
                      Expanded(child: Text(r.note, overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 12),
                      Text(timeAgo(r.time), style: mono(context, size: 11, color: c.text3)),
                    ]),
                  ),
                const PopupMenuDivider(),
                const PopupMenuItem(value: '*', child: Text('Compare revisions…')),
              ],
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(15)),
                child: Row(children: [
                  Text('REV ${shown.id}', style: mono(context, color: shown.id == latest?.id ? c.text : c.warning)),
                  const SizedBox(width: 4),
                  Icon(Icons.expand_more, size: 16, color: c.text3),
                ]),
              ),
            ),
          const SizedBox(width: 8),
          StudioButton(label: 'Share', dense: true, onPressed: () {
            ref.read(sharingIdProvider.notifier).open(null);
            context.go(Routes.prototypes);
          }),
        ]),
      ),
    );
  }
}

/// The drafting board with the device frame, dimension lines and title block.
class PreviewCanvas extends ConsumerWidget {
  const PreviewCanvas({super.key, required this.chatId});
  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final settings = ref.watch(previewSettingsProvider);
    final ws = ref.watch(workspaceViewModelProvider(chatId));
    final vm = ref.read(workspaceViewModelProvider(chatId).notifier);
    final chat = ref.watch(chatByIdProvider(chatId));
    final shown = ref.watch(shownRevisionProvider(chatId));

    return GestureDetector(
      onTap: () => vm.select(null), // tap the empty board = deselect
      child: DraftingGrid(
        child: LayoutBuilder(builder: (context, box) {
          final dev = settings.device.size;
          final showChrome = box.maxWidth > 520;
          final availW = box.maxWidth - (showChrome ? 96 : 24);
          final availH = box.maxHeight - (showChrome ? 72 : 24);
          final fit = math.min(1.0, math.min(availW / dev.width, availH / dev.height));
          final scale = (fit * settings.zoom).clamp(0.2, 2.0);
          final viewingOld = shown != null && shown.id != chat?.current?.id;

          return Stack(children: [
            Center(
              // OverflowBox lets the device keep its real size; AnimatedScale
              // then shrinks it to fit, so the generated UI lays out exactly
              // as it would on that device.
              child: OverflowBox(
                maxWidth: double.infinity,
                maxHeight: double.infinity,
                child: AnimatedScale(
                  scale: scale,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    width: dev.width,
                    height: dev.height,
                    child: Stack(clipBehavior: Clip.none, children: [
                      if (showChrome) ...[
                        Positioned(left: 0, right: 0, top: -24, child: _Dimension('${dev.width.round()} dp', horizontal: true, color: c.reference)),
                        Positioned(top: 0, bottom: 0, left: -32, child: _Dimension('${dev.height.round()} dp', horizontal: false, color: c.reference)),
                      ],
                      Positioned.fill(
                        child: AnimatedOpacity(
                          opacity: ws.generating ? 0.55 : 1,
                          duration: const Duration(milliseconds: 200),
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(settings.device == PreviewDevice.mobile ? 28 : 10),
                              border: Border.all(color: const Color(0xFF23272D), width: 6),
                              boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 30, offset: Offset(0, 12))],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: GestureDetector(
                              onTap: () {}, // keep taps inside the device from deselecting
                              child: shown == null
                                  ? const _EmptyPreview()
                                  : GeneratedPortfolioScreen(layout: shown.layout, selected: ws.selected, onSelect: vm.select),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
            if (ws.generating) Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(minHeight: 2, color: c.accent, backgroundColor: Colors.transparent)),
            if (viewingOld)
              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.warning), borderRadius: BorderRadius.circular(6)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('Viewing REV ${shown.id}', style: mono(context, color: c.warning)),
                    const SizedBox(width: 10),
                    InkWell(onTap: () => vm.viewRevision(null), child: Text('Back to latest', style: TextStyle(fontSize: 12, color: c.text, decoration: TextDecoration.underline))),
                  ]),
                ),
              ),
            if (box.maxWidth > 760 && chat != null && shown != null) Positioned(right: 16, bottom: 16, child: TitleBlock(chat: chat, revision: shown)),
          ]);
        }),
      ),
    );
  }
}

class _EmptyPreview extends StatelessWidget {
  const _EmptyPreview();
  @override
  Widget build(BuildContext context) => const ColoredBox(
        color: RefColors.background,
        child: Center(child: Text('Your screen will appear here', style: TextStyle(color: RefColors.text2))),
      );
}

class _Dimension extends StatelessWidget {
  const _Dimension(this.label, {required this.horizontal, required this.color});
  final String label;
  final bool horizontal;
  final Color color;
  @override
  Widget build(BuildContext context) {
    final tick = Container(width: horizontal ? 1 : 8, height: horizontal ? 8 : 1, color: color);
    final line = Expanded(child: Container(width: horizontal ? null : 1, height: horizontal ? 1 : null, color: color));
    final text = Padding(
      padding: const EdgeInsets.all(4),
      child: RotatedBox(quarterTurns: horizontal ? 0 : 3, child: Text(label, style: mono(context, size: 10, color: color))),
    );
    return ExcludeSemantics(
      child: horizontal ? Row(children: [tick, line, text, line, tick]) : Column(children: [tick, line, text, line, tick]),
    );
  }
}

/// Drawing-style title block: project, screen, reuse counts, revision.
class TitleBlock extends ConsumerWidget {
  const TitleBlock({super.key, required this.chat, required this.revision});
  final Chat chat;
  final Revision revision;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final rows = [
      ('PROJECT', ref.watch(projectNameProvider(chat.projectId)), c.text),
      ('SCREEN', '${chat.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_|_$'), '')}_screen.dart', c.text),
      ('REUSED', '9 widgets · 0 new colours', c.reference),
      ('NEW', '1 widget · AllocationLegend', c.accent),
      ('REV', '${revision.id} · ${timeAgo(revision.time)}', c.text),
    ];
    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.lineStrong)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        for (final (k, v, col) in rows)
          Container(
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: k == 'REV' ? Colors.transparent : c.line))),
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  width: 74,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(border: Border(right: BorderSide(color: c.line))),
                  child: Text(k, style: mono(context, size: 10, color: c.text3)),
                ),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: Text(v, overflow: TextOverflow.ellipsis, style: mono(context, size: 10, color: col)),
                  ),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}
