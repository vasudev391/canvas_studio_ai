import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../ai_model/view/model_picker.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../chat/view/chat_composer.dart';
import '../../chat/view/file_drop_area.dart';
import '../../projects/view/reference_picker.dart';
import '../view_model/welcome_view_model.dart';
import 'start_chat.dart';

/// New chat: describe a screen, attach files, or go to screenshot / SRS.
class WelcomeView extends ConsumerStatefulWidget {
  const WelcomeView({super.key});
  @override
  ConsumerState<WelcomeView> createState() => _WelcomeViewState();
}

class _WelcomeViewState extends ConsumerState<WelcomeView> {
  final _prompt = TextEditingController();

  @override
  void initState() {
    super.initState();
    _prompt.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final id = await startChat(context, () => ref.read(welcomeViewModelProvider.notifier).start(_prompt.text));
    if (id != null && mounted) {
      _prompt.clear();
      context.go(Routes.chat(id));
    }
  }

  String _greeting() {
    final h = DateTime.now().hour;
    return h < 12
        ? 'Good morning'
        : h < 17
            ? 'Good afternoon'
            : 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final vm = ref.watch(welcomeViewModelProvider);
    final notifier = ref.read(welcomeViewModelProvider.notifier);
    final user = ref.watch(sessionViewModelProvider.select((s) => s.user));
    final models = ref.watch(aiModelsViewModelProvider);
    final noModel = models.hasValue && models.value?.active == null;
    final hasText = _prompt.text.trim().isNotEmpty || vm.attachments.isNotEmpty;
    final canStart = hasText && !noModel && !notifier.readingFiles;
    final greeting = MonoLabel('${_greeting()}${user == null ? '' : ', ${user.name.split(' ').first}'}');
    const title = Text('What screen do you need?', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, height: 1.15));

    final input = ChatComposer(
      controller: _prompt,
      hint: 'Describe the screen, e.g. "A mutual fund details screen with NAV, invested amount, current value, returns and an Invest button. Phone first, bank blue."',
      attachments: vm.attachments,
      onPick: (kind) async {
        final said = await notifier.pickFiles(kind: kind);
        if (context.mounted && said.isNotEmpty) showStudioSnack(context, said.join(' '));
      },
      onRemove: notifier.removeAttachment,
      onSend: canStart ? _start : null,
      busy: vm.starting,
      sendTooltip: noModel
          ? 'Set up an AI model first'
          : notifier.readingFiles
              ? 'Your files are still being read'
          : hasText
              ? 'Send · Enter'
              : 'Describe the screen first',
      chips: const [ReferencePicker(), ModelPickerChip()],
    );

    final notice = noModel ? _ModelNotice(onSetUp: () => context.go(Routes.aiModels)) : null;

    final sub = Text('Describe it, upload a screenshot or an SRS. Approve the plan, get a working screen.', style: TextStyle(fontSize: 13, color: c.text2));
    final head = LayoutBuilder(builder: (context, box) {
      final text = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [greeting, const SizedBox(height: 8), title, const SizedBox(height: 6), sub]);
      if (box.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [text, const SizedBox(height: 16), const _StepStrip()]);
      return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(child: text), const SizedBox(width: 24), const _StepStrip()]);
    });

    // The chat box sits at the bottom with empty space above it. On a short window the page scrolls instead.
    return FileDropArea(onFiles: notifier.attach, child: LayoutBuilder(builder: (context, box) {
      final pad = box.maxWidth < Breakpoints.phone ? 16.0 : 40.0;
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(pad, pad * 0.8, pad, pad * 0.6),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 1440, minHeight: math.max(0, box.maxHeight - pad * 1.4)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Padding(padding: const EdgeInsets.only(bottom: 24), child: head),
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (notice != null) ...[notice, const SizedBox(height: 12)],
                input,
              ]),
            ]),
          ),
        ),
      );
    }));
  }
}

class _ModelNotice extends StatelessWidget {
  const _ModelNotice({required this.onSetUp});
  final VoidCallback onSetUp;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(color: c.warning.withAlpha(22), border: Border.all(color: c.warning.withAlpha(110)), borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        Icon(Icons.memory, size: 20, color: c.warning),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Connect an AI model to start', style: TextStyle(fontWeight: FontWeight.w600, color: c.text)),
            const SizedBox(height: 2),
            Text('Add your Qwen, vLLM or Ollama server once. Screens are generated by it.', style: TextStyle(fontSize: 13, color: c.text2)),
          ]),
        ),
        const SizedBox(width: 12),
        StudioButton(label: 'Set up model', kind: BtnKind.primary, dense: true, onPressed: onSetUp),
      ]),
    );
  }
}

/// Describe → Approve → Get the screen, on one line.
class _StepStrip extends StatelessWidget {
  const _StepStrip();
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    const steps = ['Describe', 'Approve the plan', 'Get the screen'];
    return Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final (i, s) in steps.indexed) ...[
        if (i > 0) Icon(Icons.arrow_forward, size: 14, color: c.text3),
        Container(
          padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
          decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: c.accent.withAlpha(30), shape: BoxShape.circle),
              child: Text('${i + 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.accent)),
            ),
            const SizedBox(width: 8),
            Text(s, style: TextStyle(fontSize: 13, color: c.text2)),
          ]),
        ),
      ],
    ]);
  }
}
