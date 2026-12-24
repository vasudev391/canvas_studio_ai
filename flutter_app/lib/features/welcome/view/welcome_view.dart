import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/attachment_chip.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../ai_model/view/model_picker.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../collab/view_model/collab_view_models.dart';
import '../../projects/view_model/projects_view_model.dart';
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
    final canStart = hasText && !noModel;
    final greeting = MonoLabel('${_greeting()}${user == null ? '' : ', ${user.name.split(' ').first}'}');
    const title = Text('What screen do you need?', style: TextStyle(fontSize: 38, fontWeight: FontWeight.w600, height: 1.15));

    final input = Container(
      decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final m in InputKind.values)
                _ModeTab(
                  label: switch (m) { InputKind.prompt => 'Describe', InputKind.screenshot => 'Screenshot', InputKind.srs => 'SRS document' },
                  icon: switch (m) { InputKind.prompt => Icons.edit_note, InputKind.screenshot => Icons.image_outlined, InputKind.srs => Icons.description_outlined },
                  on: vm.mode == m,
                  onTap: () => notifier.setMode(m),
                ),
            ]),
          ),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: switch (vm.mode) {
            InputKind.prompt => Padding(
                key: const ValueKey('p'),
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.enter, control: true): () => canStart ? _start() : null,
                      const SingleActivator(LogicalKeyboardKey.enter, meta: true): () => canStart ? _start() : null,
                    },
                    child: TextField(
                      controller: _prompt,
                      autofocus: true,
                      minLines: 3,
                      maxLines: 10,
                      style: const TextStyle(fontSize: 16, height: 1.6),
                      decoration: InputDecoration(
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: 'Describe the screen, e.g. "A mutual fund details screen with NAV, invested amount, current value, returns and an Invest button. Phone first, bank blue."',
                        hintMaxLines: 3,
                        hintStyle: TextStyle(color: c.text3, fontSize: 16, height: 1.6),
                      ),
                    ),
                  ),
                  if (vm.attachments.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final a in vm.attachments) AttachmentChip(file: a, onRemove: () => notifier.removeAttachment(a.id)),
                      ]),
                    ),
                ]),
              ),
            InputKind.screenshot => _DropZone(
                key: const ValueKey('s'),
                icon: Icons.add_photo_alternate_outlined,
                title: 'Upload a screenshot or design reference',
                sub: 'PNG, JPG, WEBP · the AI rebuilds it',
                onTap: () => context.go(Routes.screenshot)),
            InputKind.srs => _DropZone(
                key: const ValueKey('r'),
                icon: Icons.description_outlined,
                title: 'Upload an SRS / BRD document',
                sub: 'PDF, Word, Excel, PowerPoint, TXT · screens are found for you',
                onTap: () => context.go(Routes.srs)),
          },
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (vm.mode == InputKind.prompt)
                StudioButton(label: 'Attach', icon: Icons.attach_file, dense: true, kind: BtnKind.ghost, onPressed: notifier.pickFiles, tooltip: 'Images, PDF, Word, Excel, PowerPoint, text…'),
              const _ProjectPicker(),
              const ModelPickerChip(),
            ]),
            if (vm.mode == InputKind.prompt)
              StudioButton(
                label: 'Generate UI',
                icon: Icons.auto_awesome,
                kind: BtnKind.primary,
                busy: vm.starting,
                onPressed: canStart ? _start : null,
                tooltip: noModel
                    ? 'Set up an AI model first'
                    : hasText
                        ? 'Ctrl/⌘ + Enter'
                        : 'Describe the screen first',
              ),
          ]),
        ),
      ]),
    );

    final notice = noModel ? _ModelNotice(onSetUp: () => context.go(Routes.aiModels)) : null;

    final sub = Text('Describe it, upload a screenshot or an SRS. Approve the plan, get a working screen.', style: TextStyle(fontSize: 15, color: c.text2));
    final head = LayoutBuilder(builder: (context, box) {
      final text = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [greeting, const SizedBox(height: 8), title, const SizedBox(height: 6), sub]);
      if (box.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [text, const SizedBox(height: 16), const _StepStrip()]);
      return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(child: text), const SizedBox(width: 24), const _StepStrip()]);
    });

    // The chat box sits at the bottom with empty space above it. On a short window the page scrolls instead.
    return LayoutBuilder(builder: (context, box) {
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
    });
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

class _ModeTab extends StatelessWidget {
  const _ModeTab({required this.label, required this.icon, required this.on, required this.onTap});
  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Semantics(
      selected: on,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? c.accent : Colors.transparent, width: 2))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 16, color: on ? c.accent : c.text3),
            const SizedBox(width: 8),
            Text(label, style: TextStyle(color: on ? c.text : c.text2, fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
          ]),
        ),
      ),
    );
  }
}

class _DropZone extends StatelessWidget {
  const _DropZone({super.key, required this.icon, required this.title, required this.sub, required this.onTap});
  final IconData icon;
  final String title;
  final String sub;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 132,
          decoration: BoxDecoration(border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(8)),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: c.text2),
            const SizedBox(height: 8),
            Text(title, style: TextStyle(color: c.text2)),
            const SizedBox(height: 4),
            Text(sub, style: TextStyle(fontSize: 12, color: c.text3)),
          ]),
        ),
      ),
    );
  }
}

class _ProjectPicker extends ConsumerWidget {
  const _ProjectPicker();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final list = ref.watch(projectsViewModelProvider).value ?? const <ReferenceProject>[];
    final styles = ref.watch(stylesViewModelProvider).value ?? const <DesignStyle>[];
    final project = ref.watch(activeProjectProvider);
    final style = ref.watch(activeStyleProvider);
    final label = style != null ? 'Style · ${style.name}' : project?.name;
    return PopupMenuButton<String>(
      tooltip: 'Reference: a project of yours or a shared style',
      onSelected: (id) {
        if (id == '+') {
          context.go(Routes.projects);
        } else if (id == '*') {
          context.go(Routes.styles);
        } else if (id.startsWith('style:')) {
          ref.read(activeStyleIdProvider.notifier).set(id.substring(6));
        } else {
          ref.read(activeProjectIdProvider.notifier).set(id.isEmpty ? null : id);
          if (id.isEmpty) ref.read(activeStyleIdProvider.notifier).set(null);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: '', child: Row(children: [Diamond(active: label == null, reference: false), const SizedBox(width: 10), const Text('No reference')])),
        if (list.isNotEmpty) const PopupMenuItem(enabled: false, height: 28, child: MonoLabel('My projects')),
        for (final p in list) PopupMenuItem(value: p.id, child: Row(children: [Diamond(active: p.id == project?.id), const SizedBox(width: 10), Text(p.name)])),
        if (styles.isNotEmpty) const PopupMenuItem(enabled: false, height: 28, child: MonoLabel('Shared styles')),
        for (final s in styles.take(8))
          PopupMenuItem(
            value: 'style:${s.id}',
            child: Row(children: [
              Diamond(active: s.id == style?.id),
              const SizedBox(width: 10),
              Flexible(child: Text(s.name, overflow: TextOverflow.ellipsis)),
              if (s.isOfficial) ...[const SizedBox(width: 8), Text('OFFICIAL', style: mono(context, size: 9, color: c.reference))],
            ]),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: '+', child: Text('Import a project…')),
        const PopupMenuItem(value: '*', child: Text('Browse shared styles…')),
      ],
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(border: Border.all(color: label == null ? c.line : c.reference.withAlpha(110)), borderRadius: BorderRadius.circular(15)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Diamond(size: 7, active: label != null),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 200),
            child: Text(label ?? 'No reference', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: label == null ? c.text2 : c.reference)),
          ),
          Icon(Icons.expand_more, size: 16, color: c.text3),
        ]),
      ),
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
