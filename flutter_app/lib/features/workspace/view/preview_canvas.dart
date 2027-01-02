import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/di/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/html_preview.dart';
import '../../../data/models/models.dart';
import '../../../services/file_service.dart';
import '../../../services/preview_bridge.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../collab/view/approval_button.dart';
import '../../collab/view/comments_panel.dart';
import '../../collab/view/share_dialog.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../view_model/flutter_code_view_model.dart';
import '../view_model/workspace_view_model.dart';

/// Device size, zoom, undo, regenerate, revision picker and download.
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
    final picking = ref.watch(workspaceViewModelProvider(chatId).select((s) => s.picking));
    final chat = ref.watch(chatByIdProvider(chatId));
    final shown = ref.watch(shownRevisionProvider(chatId));
    final latest = chat?.current;
    final files = ref.read(fileServiceProvider);

    // Each group stays on one row. A narrow window gets a second row, a phone
    // one row that scrolls sideways.
    final groups = [
      Row(mainAxisSize: MainAxisSize.min, children: [
          Segmented<PreviewDevice>(values: PreviewDevice.values, selected: settings.device, label: (d) => d.label, onChanged: settingsVm.setDevice),
          const SizedBox(width: 12),
          StudioIconButton(icon: Icons.remove, tooltip: 'Zoom out', size: 30, onPressed: () => settingsVm.setZoom(settings.zoom - 0.1)),
          SizedBox(width: 44, child: Text('${(settings.zoom * 100).round()}%', textAlign: TextAlign.center, style: mono(context))),
          StudioIconButton(icon: Icons.add, tooltip: 'Zoom in', size: 30, onPressed: () => settingsVm.setZoom(settings.zoom + 0.1)),
          StudioIconButton(icon: Icons.fit_screen_outlined, tooltip: 'Fit (100%)', size: 30, onPressed: () => settingsVm.setZoom(1)),
          StudioIconButton(icon: Icons.fullscreen, tooltip: 'Full-screen prototype', size: 30, onPressed: shown == null ? null : () => context.go(Routes.preview(chatId))),
          if (HtmlPreview.live && shown != null) ...[
            StudioIconButton(
              icon: Icons.ads_click,
              tooltip: picking ? 'Stop picking' : 'Tap a part of the screen to change it',
              size: 30,
              selected: picking,
              onPressed: picking ? () => vm.pick(null) : shown.id == latest?.id ? vm.startPicking : null,
            ),
            const SizedBox(width: 6),
            _ViewMenu(chatId: chatId, shown: shown, canAdd: !generating && shown.id == latest?.id),
          ],
      ]),
      Row(mainAxisSize: MainAxisSize.min, children: [
          StudioButton(label: 'Undo', icon: Icons.undo, dense: true, kind: BtnKind.ghost, onPressed: generating || (chat?.revisions.length ?? 0) < 2 ? null : vm.undo),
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
                      SizedBox(width: 34, child: Text(r.id, style: mono(context, color: r.id == latest?.id ? c.accent : c.reference))),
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
          if (chat != null && shown != null)
            Padding(padding: const EdgeInsets.only(right: 8), child: ApprovalButton(chatId: chatId, revision: shown.id)),
      ]),
      Row(mainAxisSize: MainAxisSize.min, children: [
      if (chat != null && shown != null)
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: StudioButton(label: 'Share', icon: Icons.person_add_alt, dense: true, kind: BtnKind.ghost, onPressed: () => showShareDialog(context, chat)),
        ),
      if (chat != null && shown != null)
        PopupMenuButton<String>(
          tooltip: 'Download',
          onSelected: (v) async {
            if (v == 'pdf') {
              HtmlPreview.printScreens(shown.html, device: settings.size, title: '${chat.title} · REV ${shown.id}');
              return showStudioSnack(context, 'The print window opens. Choose “Save as PDF” there.');
            }
            final dart = ref.read(flutterCodeViewModelProvider(chatId).notifier).codeOf(shown);
            final ok = v == 'zip'
                ? await files.saveChatZip(chat)
                : v == 'dart' && dart != null
                    ? await files.saveText(fileName: dart.fileName, text: dart.code, mime: 'text/x-dart')
                    : await files.saveText(fileName: '${FileService.safeName(chat.title)}_rev_${shown.id}.html', text: shown.html, mime: 'text/html');
            if (ok && context.mounted) showStudioSnack(context, 'Saved');
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'html', child: Text('This screen (REV ${shown.id}) · .html')),
            if (ref.read(flutterCodeViewModelProvider(chatId).notifier).codeOf(shown) != null)
              PopupMenuItem(value: 'dart', child: Text('Its Flutter code (REV ${shown.id}) · .dart')),
            if (HtmlPreview.live) const PopupMenuItem(value: 'pdf', child: Text('All screens · PDF')),
            PopupMenuItem(value: 'zip', child: Text('All ${chat.revisions.length} revisions · .zip')),
          ],
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(6)),
            child: Row(children: [Icon(Icons.download_outlined, size: 16, color: c.text), const SizedBox(width: 6), const Text('Download', style: TextStyle(fontSize: 12))]),
          ),
        ),
      ]),
    ];
    return LayoutBuilder(
      builder: (context, box) => Container(
        width: double.infinity,
        decoration: BoxDecoration(color: c.sheet, border: Border(bottom: BorderSide(color: c.line))),
        child: box.maxWidth > 560
            ? Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), child: Wrap(spacing: 16, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: groups))
            : SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(children: [for (final g in groups) Padding(padding: const EdgeInsets.only(right: 16), child: g)]),
              ),
      ),
    );
  }
}

/// Switches the screens between their normal, empty, error and loading views,
/// and asks for the ones the page doesn't have.
class _ViewMenu extends ConsumerWidget {
  const _ViewMenu({required this.chatId, required this.shown, required this.canAdd});
  final String chatId;
  final Revision shown;
  final bool canAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final vm = ref.read(workspaceViewModelProvider(chatId).notifier);
    final there = viewsIn(shown.html), missing = viewsMissing(shown.html);
    final chosen = ref.watch(workspaceViewModelProvider(chatId).select((s) => s.view));
    final now = there.contains(chosen) ? chosen : '';
    String name(String v) => v.isEmpty ? 'Normal' : '${v[0].toUpperCase()}${v.substring(1)}';
    return PopupMenuButton<String>(
      tooltip: 'Empty, error and loading views',
      onSelected: (v) => v == '+' ? vm.send(viewsRequest(missing), added: true) : vm.showView(v),
      itemBuilder: (_) => [
        for (final v in ['', ...there]) CheckedPopupMenuItem(value: v, checked: v == now, child: Text(name(v))),
        if (missing.isNotEmpty) ...[
          const PopupMenuDivider(),
          PopupMenuItem(value: '+', enabled: canAdd, child: Text('Make the ${listOf(missing)} view${missing.length == 1 ? '' : 's'}')),
        ],
      ],
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(15)),
        child: Row(children: [
          Text('View: ${name(now)}', style: TextStyle(fontSize: 12, color: now.isEmpty ? c.text2 : c.warning)),
          const SizedBox(width: 4),
          Icon(Icons.expand_more, size: 16, color: c.text3),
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

    return DraftingGrid(
      child: LayoutBuilder(builder: (context, box) {
        final dev = settings.size;
        final showChrome = box.maxWidth > 520;
        // Room for the dimension lines (left and top) and a margin all round.
        final padL = showChrome ? 40.0 : 12.0, padT = showChrome ? 32.0 : 12.0, pad = showChrome ? 24.0 : 12.0;
        final availW = math.max(1.0, box.maxWidth - padL - pad);
        final availH = math.max(1.0, box.maxHeight - padT - pad);
        final fit = math.min(1.0, math.min(availW / dev.width, availH / dev.height));
        final scale = (fit * settings.zoom).clamp(0.2, 2.0);
        final w = dev.width * scale, h = dev.height * scale;
        final viewingOld = shown != null && shown.id != chat?.current?.id;
        final labels = showChrome && w >= 90 && h >= 90;
        // Centred, an edge moves by half of what the size changes.
        final perX = (w + padL + pad <= box.maxWidth ? 2 : 1) / scale, perY = (h + padT + pad <= box.maxHeight ? 2 : 1) / scale;

        // The device lays out at its real size (so the page renders as on that
        // device), then FittedBox scales it. The board is at least as big as
        // the canvas; zoomed in further, it scrolls instead of spilling over
        // the toolbar and chat panel.
        final board = SizedBox(
          width: math.max(box.maxWidth, w + padL + pad),
          height: math.max(box.maxHeight, h + padT + pad),
          child: Center(
            child: Padding(
              padding: EdgeInsets.only(left: padL, top: padT),
              child: SizedBox(
                width: w + pad, // the room for the handles
                height: h + pad,
                child: Stack(clipBehavior: Clip.none, children: [
                  if (labels) ...[
                    Positioned(left: 0, width: w, top: -24, child: _Dimension('${dev.width.round()} px', horizontal: true, color: c.reference)),
                    Positioned(top: 0, height: h, left: -32, child: _Dimension('${dev.height.round()} px', horizontal: false, color: c.reference)),
                  ],
                  Positioned(
                    left: 0,
                    top: 0,
                    width: w,
                    height: h,
                    child: FittedBox(
                      fit: BoxFit.fill,
                      child: SizedBox(
                        width: dev.width,
                        height: dev.height,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(settings.device == PreviewDevice.mobile ? 28 : 10),
                            border: Border.all(color: const Color(0xFF23272D), width: 6),
                            boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 30, offset: Offset(0, 12))],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: shown == null
                              ? _EmptyPreview(generating: ws.generating, received: ws.received)
                              : Stack(children: [
                                  Positioned.fill(child: HtmlPreview(html: shown.html, view: ws.view, picking: ws.picking, onPicked: vm.pick)),
                                  Positioned.fill(child: CommentPinsLayer(chatId: chatId, revisionId: shown.id)),
                                ]),
                        ),
                      ),
                    ),
                  ),
                  if (showChrome) ...[
                    Positioned(left: w, top: 0, width: pad, height: h, child: _SizeHandle(key: const Key('size-width'), perX: perX)),
                    Positioned(left: 0, top: h, width: w, height: pad, child: _SizeHandle(key: const Key('size-height'), perY: perY)),
                    Positioned(left: w, top: h, width: pad, height: pad, child: _SizeHandle(key: const Key('size-both'), perX: perX, perY: perY)),
                  ],
                ]),
              ),
            ),
          ),
        );

        return ClipRect(
          child: Stack(children: [
          // Behind the device, so it never covers the screen or a handle.
          if (box.maxWidth > 760 && chat != null && shown != null && settings.zoom <= 1) Positioned(right: 16, bottom: 16, child: TitleBlock(chat: chat, revision: shown)),
          Positioned.fill(child: _ZoomScroll(child: board)),
          if (ws.generating) Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(minHeight: 2, color: c.accent, backgroundColor: Colors.transparent)),
          if (ws.generating && shown != null)
            Positioned(
              top: 12,
              right: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.accent.withAlpha(140)), borderRadius: BorderRadius.circular(6)),
                child: Text(ws.received == 0 ? 'Waiting for the model…' : 'Receiving… ${(ws.received / 1024).toStringAsFixed(1)} KB', style: mono(context, color: c.accent)),
              ),
            ),
          if (ws.picking)
            Positioned(
              top: 12,
              left: 12,
              right: 12,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.accent), borderRadius: BorderRadius.circular(6)),
                  child: const Text('Tap the part you want to change', style: TextStyle(fontSize: 12)),
                ),
              ),
            ),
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
        ]),
        );
      }),
    );
  }
}

/// An edge or the corner of the device: drag it to change the size. [perX] and
/// [perY]: pixels of the device per pixel dragged; 0 = not in that direction.
class _SizeHandle extends ConsumerStatefulWidget {
  const _SizeHandle({super.key, this.perX = 0, this.perY = 0});
  final double perX, perY;
  @override
  ConsumerState<_SizeHandle> createState() => _SizeHandleState();
}

class _SizeHandleState extends ConsumerState<_SizeHandle> {
  bool _hover = false;
  Size? _to; // where the drag is, also past the smallest and biggest size

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final vm = ref.read(previewSettingsProvider.notifier);
    final x = widget.perX > 0, y = widget.perY > 0;
    final color = _hover || _to != null ? c.accent : c.lineStrong;
    void end() => setState(() => _to = null);
    return Tooltip(
      message: 'Drag to change the ${x && y ? 'size' : x ? 'width' : 'height'}. Double-click for the normal size.',
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: x && y ? SystemMouseCursors.resizeUpLeftDownRight : x ? SystemMouseCursors.resizeLeftRight : SystemMouseCursors.resizeUpDown,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onDoubleTap: () => vm.setSize(null),
          onPanStart: (_) => setState(() => _to = ref.read(previewSettingsProvider).size),
          onPanUpdate: (d) => vm.setSize(_to = Size(_to!.width + d.delta.dx * widget.perX, _to!.height + d.delta.dy * widget.perY)),
          onPanEnd: (_) => end(),
          onPanCancel: end,
          child: x && y
              ? Align(alignment: Alignment.topLeft, child: Icon(Icons.south_east, size: 14, color: color))
              : Center(
                  child: Container(
                    width: x ? 4 : 40,
                    height: x ? 40 : 4,
                    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Scrolls the drafting board both ways when the device is zoomed past the
/// canvas. Its own controllers, so the scrollbars belong to this view only.
class _ZoomScroll extends StatefulWidget {
  const _ZoomScroll({required this.child});
  final Widget child;
  @override
  State<_ZoomScroll> createState() => _ZoomScrollState();
}

class _ZoomScrollState extends State<_ZoomScroll> {
  final _h = ScrollController();
  final _v = ScrollController();

  @override
  void dispose() {
    _h.dispose();
    _v.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(
        controller: _v,
        child: SingleChildScrollView(
          controller: _v,
          child: Scrollbar(
            controller: _h,
            notificationPredicate: (n) => n.depth == 0,
            child: SingleChildScrollView(controller: _h, scrollDirection: Axis.horizontal, child: widget.child),
          ),
        ),
      );
}

class _EmptyPreview extends StatelessWidget {
  const _EmptyPreview({required this.generating, required this.received});
  final bool generating;
  final int received;
  @override
  Widget build(BuildContext context) => ColoredBox(
        color: const Color(0xFFF4F6FA),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (generating) const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(height: 12),
            Text(
              generating ? (received == 0 ? 'Waiting for the model…' : 'Writing the screen… ${(received / 1024).toStringAsFixed(1)} KB') : 'Your screen will appear here',
              style: const TextStyle(color: Color(0xFF5B6478)),
            ),
          ]),
        ),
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
    return ExcludeSemantics(child: horizontal ? Row(children: [tick, line, text, line, tick]) : Column(children: [tick, line, text, line, tick]));
  }
}

/// Drawing-style title block: project, screen, model, revision.
class TitleBlock extends ConsumerWidget {
  const TitleBlock({super.key, required this.chat, required this.revision});
  final Chat chat;
  final Revision revision;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final rows = [
      ('PROJECT', ref.watch(projectNameProvider(chat.projectId)), chat.projectId == null ? c.text2 : c.reference),
      ('SCREEN', '${FileService.safeName(chat.title)}.html', c.text),
      ('MODEL', revision.model.isEmpty ? '—' : revision.model, c.text),
      ('SIZE', revision.diff, c.text2),
      ('REV', '${revision.id} · ${timeAgo(revision.time)}', c.accent),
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
                Flexible(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5), child: Text(v, overflow: TextOverflow.ellipsis, style: mono(context, size: 10, color: col)))),
              ]),
            ),
          ),
      ]),
    );
  }
}
