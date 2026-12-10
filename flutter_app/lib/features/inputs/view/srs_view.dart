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

/// SRS → UI: requirements highlighted on the left, extracted screens and the
/// user flow on the right. Pick screens, then generate.
class SrsView extends ConsumerWidget {
  const SrsView({super.key});

  // TODO(frontend): real file picker (file_picker needs install approval).
  void _choose(WidgetRef ref) => ref.read(srsViewModelProvider.notifier).analyse(bytes: const [], fileName: 'Fund_Details_SRS_v2.pdf');

  Future<void> _generate(BuildContext context, WidgetRef ref, {required bool all}) async {
    final prompt = ref.read(srsViewModelProvider.notifier).promptFor(all: all);
    ref.read(welcomeViewModelProvider.notifier).setMode(InputKind.srs);
    final id = await ref.read(welcomeViewModelProvider.notifier).start(prompt);
    if (id != null && context.mounted) context.go(Routes.chat(id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final state = ref.watch(srsViewModelProvider);
    final project = ref.watch(activeProjectProvider);

    return state.when(
      loading: () => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
          const SizedBox(height: 14),
          Text('Reading requirements and finding screens…', style: TextStyle(color: c.text2)),
        ]),
      ),
      error: (e, _) => ErrorPanel(error: e, onRetry: ref.read(srsViewModelProvider.notifier).reset),
      data: (a) {
        if (a == null) {
          return PageBody(maxWidth: 720, children: [
            const PageHeading(kicker: 'New chat', title: 'SRS to UI', description: 'Upload an SRS or BRD. The AI pulls out each screen, its fields, buttons, validations and navigation.'),
            const SizedBox(height: 24),
            InkWell(
              onTap: () => _choose(ref),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                height: 240,
                decoration: BoxDecoration(border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(10), color: c.bg1),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.description_outlined, size: 32, color: c.text2),
                  const SizedBox(height: 12),
                  const Text('Choose a document', style: TextStyle(fontWeight: FontWeight.w500)),
                  const SizedBox(height: 4),
                  Text('PDF, DOCX or TXT · never include client personal data', style: TextStyle(fontSize: 12, color: c.text3)),
                ]),
              ),
            ),
          ]);
        }
        final selected = a.screens.where((s) => s.selected).length;
        final doc = _Document(a);
        final picker = ListView(padding: const EdgeInsets.all(28), shrinkWrap: true, children: [
          MonoLabel('Extracted · ${a.screens.length} screens'),
          const SizedBox(height: 6),
          const Text('Pick the screens to generate', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
          const SizedBox(height: 18),
          Container(
            decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              for (final s in a.screens)
                CheckboxListTile(
                  value: s.selected,
                  onChanged: (_) => ref.read(srsViewModelProvider.notifier).toggle(s.code),
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Row(children: [
                    SizedBox(width: 30, child: Text(s.code, style: mono(context, color: s.selected ? c.accent : c.text3))),
                    Expanded(child: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w500))),
                    Text(s.refs, style: mono(context, size: 11, color: c.text3)),
                  ]),
                  subtitle: Padding(padding: const EdgeInsets.only(left: 30), child: Text(s.summary, style: TextStyle(fontSize: 12, color: c.text3))),
                ),
            ]),
          ),
          const SizedBox(height: 20),
          const MonoLabel('User flow'),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (var i = 0; i < a.screens.length; i++) ...[
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(color: c.bg2, border: Border.all(color: a.screens[i].selected ? c.accent : c.lineStrong), borderRadius: BorderRadius.circular(5)),
                child: Text('${a.screens[i].code} ${a.screens[i].name}', style: TextStyle(fontSize: 12, color: a.screens[i].selected ? c.text : c.text3)),
              ),
              if (i < a.screens.length - 1) Icon(Icons.arrow_forward, size: 14, color: c.text3),
            ],
          ]),
          if (a.question != null) ...[
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(border: Border.all(color: c.warning.withAlpha(120)), borderRadius: BorderRadius.circular(6)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('?', style: TextStyle(color: c.warning, fontWeight: FontWeight.w600)),
                const SizedBox(width: 10),
                Expanded(child: Text(a.question!, style: TextStyle(fontSize: 12, height: 1.5, color: c.text2))),
              ]),
            ),
          ],
          const SizedBox(height: 24),
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('◆ ${project?.name ?? ''}', style: mono(context, color: c.reference)),
            StudioButton(label: 'Generate full flow', onPressed: () => _generate(context, ref, all: true)),
            StudioButton(label: 'Generate $selected screen${selected == 1 ? '' : 's'}', kind: BtnKind.primary, onPressed: selected == 0 ? null : () => _generate(context, ref, all: false)),
          ]),
        ]);
        return LayoutBuilder(builder: (context, box) {
          if (box.maxWidth < 900) return ListView(children: [doc, picker]);
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [SizedBox(width: 520, child: SingleChildScrollView(child: doc)), Expanded(child: picker)]);
        });
      },
    );
  }
}

class _Document extends StatelessWidget {
  const _Document(this.a);
  final SrsAnalysis a;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      color: c.bg1,
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(a.fileName, style: mono(context, color: c.text), overflow: TextOverflow.ellipsis)),
          Text('${a.pages} pages', style: mono(context, color: c.text3)),
        ]),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(26),
          decoration: BoxDecoration(color: const Color(0xFFE8E4DA), borderRadius: BorderRadius.circular(2)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Functional requirements', style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF1C1F24))),
            const SizedBox(height: 12),
            for (final p in a.paragraphs)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Container(
                  padding: const EdgeInsets.only(left: 8),
                  decoration: BoxDecoration(
                    color: p.screen != null ? const Color(0x29FF6B3D) : null,
                    border: p.screen != null ? const Border(left: BorderSide(color: Color(0xFFC8461C), width: 2)) : null,
                  ),
                  child: Text.rich(TextSpan(children: [
                    if (p.screen != null) TextSpan(text: '[${p.screen}] ', style: mono(context, color: const Color(0xFFB8461F))),
                    TextSpan(text: p.text),
                  ]), style: const TextStyle(fontFamily: 'IBM Plex Serif', fontFamilyFallback: ['Georgia', 'serif'], fontSize: 13, height: 1.7, color: Color(0xFF1C1F24))),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}
