import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../../welcome/view_model/welcome_view_model.dart';
import '../view_model/inputs_view_model.dart';

/// Screenshot → UI: shows what was detected and which project widget each
/// part maps to, then recreates the screen.
class ScreenshotView extends ConsumerStatefulWidget {
  const ScreenshotView({super.key});
  @override
  ConsumerState<ScreenshotView> createState() => _ScreenshotViewState();
}

class _ScreenshotViewState extends ConsumerState<ScreenshotView> {
  bool createChipRow = true;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  // TODO(frontend): replace with a real picker. `file_picker` (pub.dev) works
  // on all six platforms but needs install approval; until then we send a
  // sample so the flow can be demoed end to end.
  void _choose() => ref.read(screenshotViewModelProvider.notifier).analyse(bytes: const [], fileName: 'competitor_fund_list.png');

  Future<void> _recreate(ScreenshotAnalysis a) async {
    ref.read(welcomeViewModelProvider.notifier).setMode(InputKind.screenshot);
    final noMatch = a.parts.where((p) => p.widget == null).map((p) => p.label).join(', ');
    final prompt = 'Recreate ${a.fileName} with existing widgets. '
        '${noMatch.isEmpty ? '' : 'For $noMatch: ${createChipRow ? 'create FilterChipRow from NJChip + AppColors' : 'use NJDropdown instead'}. '}'
        '${_note.text}';
    final id = await ref.read(welcomeViewModelProvider.notifier).start(prompt);
    if (id != null && mounted) context.go(Routes.chat(id));
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final state = ref.watch(screenshotViewModelProvider);
    final project = ref.watch(activeProjectProvider);

    return state.when(
      loading: () => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
          const SizedBox(height: 14),
          Text('Finding components and matching them to ${project?.name ?? 'your project'}…', style: TextStyle(color: c.text2)),
        ]),
      ),
      error: (e, _) => ErrorPanel(error: e, onRetry: ref.read(screenshotViewModelProvider.notifier).reset),
      data: (a) => a == null
          ? _Upload(onChoose: _choose)
          : LayoutBuilder(builder: (context, box) {
              final shot = DraftingGrid(child: Center(child: Padding(padding: const EdgeInsets.all(24), child: _Annotated(a))));
              final side = _Findings(
                analysis: a,
                projectName: project?.name ?? '',
                createChipRow: createChipRow,
                onChipRow: (v) => setState(() => createChipRow = v),
                note: _note,
                onBack: ref.read(screenshotViewModelProvider.notifier).reset,
                onRecreate: () => _recreate(a),
              );
              if (box.maxWidth < 900) return ListView(children: [SizedBox(height: 560, child: shot), side]);
              return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: shot), SizedBox(width: 440, child: side)]);
            }),
    );
  }
}

class _Upload extends StatelessWidget {
  const _Upload({required this.onChoose});
  final VoidCallback onChoose;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return PageBody(maxWidth: 720, children: [
      const PageHeading(kicker: 'Step 1 of 3', title: 'Screenshot to UI', description: 'Upload an existing screen or a design reference. The AI finds its parts and rebuilds it with your project’s widgets.'),
      const SizedBox(height: 24),
      InkWell(
        onTap: onChoose,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 240,
          decoration: BoxDecoration(border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(10), color: c.bg1),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.add_photo_alternate_outlined, size: 32, color: c.text2),
            const SizedBox(height: 12),
            const Text('Choose a screenshot', style: TextStyle(fontWeight: FontWeight.w500)),
            const SizedBox(height: 4),
            Text('PNG or JPG · paste from clipboard also works', style: TextStyle(fontSize: 12, color: c.text3)),
          ]),
        ),
      ),
    ]);
  }
}

class _Annotated extends StatelessWidget {
  const _Annotated(this.a);
  final ScreenshotAnalysis a;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Text(a.fileName, style: mono(context)),
      const SizedBox(height: 12),
      Flexible(
        child: AspectRatio(
          aspectRatio: 330 / 680,
          child: Container(
            decoration: BoxDecoration(border: Border.all(color: const Color(0xFF23272D), width: 6), borderRadius: BorderRadius.circular(26), color: c.bg2),
            child: LayoutBuilder(builder: (context, box) {
              return Stack(children: [
                Center(child: Text('Reference screenshot', style: TextStyle(color: c.text3, fontSize: 12))),
                for (final p in a.parts)
                  Positioned(
                    left: p.rect.left * box.maxWidth,
                    top: p.rect.top * box.maxHeight,
                    width: p.rect.width * box.maxWidth,
                    height: p.rect.height * box.maxHeight,
                    child: _Box(part: p),
                  ),
              ]);
            }),
          ),
        ),
      ),
    ]);
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.part});
  final DetectedPart part;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final col = part.widget == null ? c.accent : c.reference;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOut,
      builder: (context, t, child) => Opacity(opacity: t, child: child),
      child: Container(
        decoration: BoxDecoration(border: Border.all(color: col, width: 1.5), color: col.withAlpha(20)),
        alignment: Alignment.topLeft,
        child: Container(
          color: col,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          child: Text(part.widget == null ? '${part.label} · no match' : part.label, style: mono(context, size: 9, color: c.onAccent), overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}

class _Findings extends StatelessWidget {
  const _Findings({required this.analysis, required this.projectName, required this.createChipRow, required this.onChipRow, required this.note, required this.onBack, required this.onRecreate});
  final ScreenshotAnalysis analysis;
  final String projectName;
  final bool createChipRow;
  final ValueChanged<bool> onChipRow;
  final TextEditingController note;
  final VoidCallback onBack;
  final VoidCallback onRecreate;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final matched = analysis.parts.where((p) => p.widget != null).length;
    return Container(
      decoration: BoxDecoration(color: c.bg1, border: Border(left: BorderSide(color: c.line))),
      child: ListView(padding: const EdgeInsets.all(24), shrinkWrap: true, children: [
        const MonoLabel('Step 2 of 3 · analysed'),
        const SizedBox(height: 6),
        const Text('Recreate with your widgets', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text('I found ${analysis.parts.length} parts. $matched map to widgets you already have.', style: TextStyle(color: c.text2)),
        const SizedBox(height: 20),
        MonoLabel('Components → $projectName'),
        for (final p in analysis.parts)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(p.label)),
                Text(p.widget == null ? '◇ no match' : '◆ ${p.widget}', style: mono(context, color: p.widget == null ? c.accent : c.reference)),
                SizedBox(width: 44, child: Text(p.widget == null ? '' : '${p.match}%', textAlign: TextAlign.right, style: mono(context, color: c.text3))),
              ]),
              if (p.widget == null) ...[
                const SizedBox(height: 6),
                for (final (value, label) in const [(true, 'Create FilterChipRow from NJChip + AppColors'), (false, 'Use NJDropdown instead')])
                  Semantics(
                    inMutuallyExclusiveGroup: true,
                    checked: createChipRow == value,
                    child: InkWell(
                      onTap: () => onChipRow(value),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(children: [
                          Icon(createChipRow == value ? Icons.radio_button_checked : Icons.radio_button_off, size: 18, color: createChipRow == value ? c.accent : c.lineStrong),
                          const SizedBox(width: 10),
                          Expanded(child: Text(label, style: TextStyle(fontSize: 12, color: c.text2))),
                        ]),
                      ),
                    ),
                  ),
              ],
            ]),
          ),
        const SizedBox(height: 20),
        const MonoLabel('Colours → nearest token'),
        const SizedBox(height: 10),
        for (final m in analysis.colours)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              Container(width: 16, height: 16, color: Color(0xFF000000 | m.found)),
              const SizedBox(width: 8),
              Text('#${m.found.toRadixString(16).toUpperCase().padLeft(6, '0')}', style: mono(context)),
              Text('  →  ', style: mono(context, color: c.text3)),
              Container(width: 16, height: 16, color: Color(0xFF000000 | m.token)),
              const SizedBox(width: 8),
              Text(m.tokenName, style: mono(context, color: c.reference)),
            ]),
          ),
        Text(analysis.spacingNote, style: TextStyle(fontSize: 12, color: c.text3)),
        const SizedBox(height: 20),
        TextField(controller: note, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Anything to change?', hintText: 'e.g. Keep our header style, add a sort option', alignLabelWithHint: true)),
        const SizedBox(height: 20),
        Row(children: [
          StudioButton(label: 'Back', onPressed: onBack),
          const SizedBox(width: 8),
          Expanded(child: StudioButton(label: 'Recreate screen', kind: BtnKind.primary, expand: true, onPressed: onRecreate)),
        ]),
      ]),
    );
  }
}
