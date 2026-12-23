import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../ai_model/view/model_picker.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../../welcome/view_model/welcome_view_model.dart';
import '../view_model/inputs_view_model.dart';
import '../../welcome/view/start_chat.dart';

/// Screenshot → UI: upload a screen or design reference and the model
/// rebuilds it (in the reference project's style when one is chosen).
class ScreenshotView extends ConsumerStatefulWidget {
  const ScreenshotView({super.key});
  @override
  ConsumerState<ScreenshotView> createState() => _ScreenshotViewState();
}

class _ScreenshotViewState extends ConsumerState<ScreenshotView> {
  final _note = TextEditingController();
  bool starting = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _recreate(Attachment img) async {
    setState(() => starting = true);
    final project = ref.read(activeProjectProvider);
    final prompt = 'Recreate the attached screenshot as a working screen'
        '${project == null ? '' : ', using the ${project.name} design system instead of the screenshot’s own colours'}.'
        '${_note.text.trim().isEmpty ? '' : ' Also: ${_note.text.trim()}'}';
    final id = await startChat(context, () => ref.read(welcomeViewModelProvider.notifier).start(prompt, attachments: [img], input: InputKind.screenshot));
    if (!mounted) return;
    setState(() => starting = false);
    if (id != null) {
      ref.read(screenshotViewModelProvider.notifier).reset();
      context.go(Routes.chat(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final img = ref.watch(screenshotViewModelProvider);
    final vm = ref.read(screenshotViewModelProvider.notifier);
    final llm = ref.watch(activeLlmProvider);

    if (img == null) {
      return PageBody(maxWidth: 720, children: [
        const PageHeading(kicker: 'New chat', title: 'Screenshot to UI', description: 'Upload an existing screen or a design reference. The model rebuilds it as a working prototype.'),
        const SizedBox(height: 24),
        InkWell(
          onTap: vm.pick,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 240,
            decoration: BoxDecoration(border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(10), color: c.bg1),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.add_photo_alternate_outlined, size: 32, color: c.text2),
              const SizedBox(height: 12),
              const Text('Choose an image', style: TextStyle(fontWeight: FontWeight.w500)),
              const SizedBox(height: 4),
              Text('PNG, JPG, WEBP, GIF', style: TextStyle(fontSize: 12, color: c.text3)),
            ]),
          ),
        ),
        if (llm != null && !llm.vision) ...[const SizedBox(height: 16), _VisionWarning(name: llm.name)],
      ]);
    }

    final shot = DraftingGrid(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${img.name} · ${img.sizeLabel}', style: mono(context)),
            const SizedBox(height: 12),
            Flexible(
              child: Container(
                decoration: BoxDecoration(border: Border.all(color: const Color(0xFF23272D), width: 6), borderRadius: BorderRadius.circular(16), color: c.bg2),
                clipBehavior: Clip.antiAlias,
                child: img.bytes == null ? const SizedBox(width: 200, height: 300) : Image.memory(img.bytes!, fit: BoxFit.contain),
              ),
            ),
          ]),
        ),
      ),
    );

    final side = Container(
      decoration: BoxDecoration(color: c.bg1, border: Border(left: BorderSide(color: c.line))),
      child: ListView(padding: const EdgeInsets.all(24), shrinkWrap: true, children: [
        const MonoLabel('Step 2 of 2'),
        const SizedBox(height: 6),
        const Text('Rebuild this screen', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Text('The image goes to your model with the reference project’s design system, and the result opens in the workspace.', style: TextStyle(color: c.text2, height: 1.5)),
        const SizedBox(height: 18),
        const Wrap(spacing: 8, runSpacing: 8, children: [ModelPickerChip()]),
        if (llm != null && !llm.vision) ...[const SizedBox(height: 12), _VisionWarning(name: llm.name)],
        const SizedBox(height: 18),
        TextField(controller: _note, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Anything to change? (optional)', hintText: 'e.g. Keep our header style, add a sort option', alignLabelWithHint: true)),
        const SizedBox(height: 20),
        Row(children: [
          StudioButton(label: 'Choose another', onPressed: vm.pick),
          const SizedBox(width: 8),
          Expanded(child: StudioButton(label: 'Recreate screen', kind: BtnKind.primary, expand: true, busy: starting, onPressed: () => _recreate(img))),
        ]),
      ]),
    );

    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 900) return ListView(children: [SizedBox(height: 480, child: shot), side]);
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: shot), SizedBox(width: 420, child: side)]);
    });
  }
}

class _VisionWarning extends StatelessWidget {
  const _VisionWarning({required this.name});
  final String name;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: c.warning.withAlpha(140)), borderRadius: BorderRadius.circular(6)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.visibility_off_outlined, size: 16, color: c.warning),
        const SizedBox(width: 8),
        Expanded(
          child: Text('$name is not set to read images. If your model can (e.g. Qwen-VL), turn on “Reads images” in Settings → AI model.', style: TextStyle(fontSize: 12, height: 1.4, color: c.warning)),
        ),
      ]),
    );
  }
}
