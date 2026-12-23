import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/attachment_chip.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../ai_model/view/model_picker.dart';
import '../../welcome/view_model/welcome_view_model.dart';
import '../view_model/inputs_view_model.dart';
import '../../welcome/view/start_chat.dart';

/// SRS → UI: the model reads the document, lists the screens it needs,
/// and you pick which ones to generate.
class SrsView extends ConsumerWidget {
  const SrsView({super.key});

  Future<void> _generate(BuildContext context, WidgetRef ref, SrsAnalysis a, {required bool all}) async {
    final prompt = ref.read(srsViewModelProvider.notifier).promptFor(all: all);
    final id = await startChat(context, () => ref.read(welcomeViewModelProvider.notifier).start(prompt, attachments: [a.document], input: InputKind.srs));
    if (id != null && context.mounted) context.go(Routes.chat(id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final state = ref.watch(srsViewModelProvider);
    final vm = ref.read(srsViewModelProvider.notifier);

    Widget upload({Object? error}) => PageBody(maxWidth: 720, children: [
          const PageHeading(kicker: 'New chat', title: 'SRS to UI', description: 'Upload an SRS or BRD. Your model reads it and lists each screen with its fields, buttons, validations and navigation.'),
          const SizedBox(height: 24),
          InkWell(
            onTap: vm.pickAndAnalyse,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: 220,
              decoration: BoxDecoration(border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(10), color: c.bg1),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.description_outlined, size: 32, color: c.text2),
                const SizedBox(height: 12),
                const Text('Choose a document', style: TextStyle(fontWeight: FontWeight.w500)),
                const SizedBox(height: 4),
                Text('PDF, Word, Excel, PowerPoint, TXT, Markdown · never include client personal data', style: TextStyle(fontSize: 12, color: c.text3)),
              ]),
            ),
          ),
          const SizedBox(height: 14),
          const Wrap(children: [ModelPickerChip()]),
          if (error != null) ...[const SizedBox(height: 16), ErrorPanel(error: error, onRetry: vm.pickAndAnalyse)],
        ]);

    return state.when(
      loading: () => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
          const SizedBox(height: 14),
          Text('Your model is reading the document…', style: TextStyle(color: c.text2)),
          const SizedBox(height: 4),
          Text('Long documents can take a minute.', style: TextStyle(fontSize: 12, color: c.text3)),
        ]),
      ),
      error: (e, _) => upload(error: e),
      data: (a) {
        if (a == null) return upload();
        final selected = a.screens.where((s) => s.selected).length;
        final doc = Container(
          color: c.bg1,
          padding: const EdgeInsets.all(20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AttachmentChip(file: a.document),
            const SizedBox(height: 14),
            if (a.summary.isNotEmpty) ...[Text(a.summary, style: const TextStyle(height: 1.5)), const SizedBox(height: 14)],
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: const Color(0xFFE8E4DA), borderRadius: BorderRadius.circular(2)),
              child: Text(
                (a.document.text ?? '').length > 4000 ? '${a.document.text!.substring(0, 4000)}…' : (a.document.text ?? ''),
                style: const TextStyle(fontFamily: 'IBM Plex Serif', fontFamilyFallback: ['Georgia', 'serif'], fontSize: 12.5, height: 1.65, color: Color(0xFF1C1F24)),
              ),
            ),
          ]),
        );
        final picker = ListView(padding: const EdgeInsets.all(28), shrinkWrap: true, children: [
          MonoLabel('Found ${a.screens.length} screens'),
          const SizedBox(height: 6),
          const Text('Pick the screens to generate', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
          const SizedBox(height: 18),
          if (a.screens.isEmpty) Text('The model found no screens. Try a clearer document or another model.', style: TextStyle(color: c.text3)),
          if (a.screens.isNotEmpty)
            Container(
              decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                for (final s in a.screens)
                  CheckboxListTile(
                    value: s.selected,
                    onChanged: (_) => vm.toggle(s.code),
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Row(children: [
                      SizedBox(width: 34, child: Text(s.code, style: mono(context, color: s.selected ? c.accent : c.text3))),
                      Expanded(child: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w500))),
                      if (s.refs.isNotEmpty) Flexible(child: Text(s.refs, overflow: TextOverflow.ellipsis, style: mono(context, size: 11, color: c.text3))),
                    ]),
                    subtitle: Padding(padding: const EdgeInsets.only(left: 34), child: Text(s.summary, style: TextStyle(fontSize: 12, color: c.text3))),
                  ),
              ]),
            ),
          if (a.screens.length > 1) ...[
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
          ],
          for (final q in a.questions) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(border: Border.all(color: c.warning.withAlpha(120)), borderRadius: BorderRadius.circular(6)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('?', style: TextStyle(color: c.warning, fontWeight: FontWeight.w600)),
                const SizedBox(width: 10),
                Expanded(child: Text(q, style: TextStyle(fontSize: 12, height: 1.5, color: c.text2))),
              ]),
            ),
          ],
          const SizedBox(height: 24),
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            StudioButton(label: 'Another document', kind: BtnKind.ghost, onPressed: vm.reset),
            StudioButton(label: 'Generate full flow', onPressed: a.screens.isEmpty ? null : () => _generate(context, ref, a, all: true)),
            StudioButton(label: 'Generate $selected screen${selected == 1 ? '' : 's'}', kind: BtnKind.primary, onPressed: selected == 0 ? null : () => _generate(context, ref, a, all: false)),
          ]),
        ]);
        return LayoutBuilder(builder: (context, box) {
          if (box.maxWidth < 900) return ListView(children: [doc, picker]);
          return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [SizedBox(width: 500, child: SingleChildScrollView(child: doc)), Expanded(child: picker)]);
        });
      },
    );
  }
}
