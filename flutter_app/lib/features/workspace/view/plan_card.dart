import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../view_model/workspace_view_model.dart';

/// The model's plan for a request: what it understood, what it saw in the
/// screenshots, the screens and approach, and questions to answer. Nothing is
/// built until "Yes, build it" (or a typed yes).
class PlanCard extends ConsumerStatefulWidget {
  const PlanCard({super.key, required this.chatId, required this.index, required this.plan});
  final String chatId;
  final int index; // position of this message in the chat
  final DesignPlan plan;

  @override
  ConsumerState<PlanCard> createState() => _PlanCardState();
}

class _PlanCardState extends ConsumerState<PlanCard> {
  late List<String> answers = List.filled(widget.plan.questions.length, '');
  late final List<TextEditingController> other = [for (final _ in widget.plan.questions) TextEditingController()];
  late final List<bool> typing = List.filled(widget.plan.questions.length, false);

  @override
  void dispose() {
    for (final c in other) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> get _final => [for (final (i, a) in answers.indexed) typing[i] ? other[i].text.trim() : a];

  void _changed(VoidCallback change) {
    setState(change);
    ref.read(workspaceViewModelProvider(widget.chatId).notifier).draftAnswers(widget.index, _final);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final p = widget.plan;
    // After a reply there is a newer plan; only that one can be built.
    final latest = ref.watch(chatByIdProvider(widget.chatId).select((chat) => chat?.messages.lastIndexWhere((m) => m.plan != null))) == widget.index;
    final open = p.waiting && latest;
    final generating = ref.watch(workspaceViewModelProvider(widget.chatId).select((s) => s.generating));
    final answered = _final.where((a) => a.isNotEmpty).length;

    Widget section(String label, Widget child) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [MonoLabel(label), const SizedBox(height: 4), child]),
        );
    Widget body(String text) => SelectableText(text, style: TextStyle(fontSize: 13, height: 1.5, color: c.text));

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.bg2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: open ? c.accent.withAlpha(110) : c.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(p.waiting ? Icons.fact_check_outlined : Icons.check_circle_outline, size: 16, color: open ? c.accent : p.waiting ? c.text3 : c.success),
          const SizedBox(width: 8),
          Expanded(child: Text(open ? 'Plan · waiting for your yes' : p.waiting ? 'Earlier plan · replaced by the one below' : 'Plan approved', style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
        section('What you want', body(p.summary)),
        if (p.fromDocs.isNotEmpty) section('From your document', body(p.fromDocs)),
        if (p.fromImages.isNotEmpty) section('From your screenshot', body(p.fromImages)),
        if (p.screens.isNotEmpty)
          section(
            p.screens.length == 1 ? 'Screen' : '${p.screens.length} screens',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final (i, s) in p.screens.indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: '${i + 1}. ${s.name}', style: const TextStyle(fontWeight: FontWeight.w500)),
                    if (s.purpose.isNotEmpty) TextSpan(text: ' — ${s.purpose}', style: TextStyle(color: c.text2)),
                  ]), style: const TextStyle(fontSize: 13, height: 1.45)),
                ),
            ]),
          ),
        if (p.approach.isNotEmpty) section('How I’ll design it', body(p.approach)),
        if (p.questions.isNotEmpty)
          section(
            open ? 'Questions (answer what you can)' : p.waiting ? 'Questions' : 'Your answers',
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, q) in p.questions.indexed) open ? _question(context, i, q) : _answer(context, q, i < p.answers.length ? p.answers[i] : ''),
            ]),
          ),
        if (open) ...[
          const SizedBox(height: 14),
          const Text('Are you ready for me to build the UI?', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: Text(
                '${p.questions.isEmpty ? '' : '$answered of ${p.questions.length} answered. '}Press the button or type “yes”. To change something, write it below and I’ll update the plan.',
                style: TextStyle(fontSize: 12, color: c.text3, height: 1.4),
              ),
            ),
            const SizedBox(width: 10),
            StudioButton(
              label: 'Yes, build it',
              icon: Icons.play_arrow_rounded,
              kind: BtnKind.primary,
              dense: true,
              busy: generating,
              onPressed: generating ? null : () => ref.read(workspaceViewModelProvider(widget.chatId).notifier).approve(widget.index, _final),
            ),
          ]),
        ],
      ]),
    );
  }

  Widget _question(BuildContext context, int i, PlanQuestion q) {
    final c = StudioColors.of(context);
    Widget option(String label, bool on, VoidCallback onTap) => InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: on ? c.accent.withAlpha(36) : null,
              border: Border.all(color: on ? c.accent : c.line),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(label, style: TextStyle(fontSize: 12, color: on ? c.text : c.text2)),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${i + 1}. ${q.question}', style: const TextStyle(fontSize: 13, height: 1.4)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final o in q.options)
            option(o, !typing[i] && answers[i] == o, () => _changed(() {
                  typing[i] = false;
                  answers[i] = answers[i] == o ? '' : o;
                })),
          option(q.options.isEmpty ? 'Answer' : 'Other…', typing[i], () => _changed(() => typing[i] = !typing[i])),
        ]),
        if (typing[i])
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: TextField(
              controller: other[i],
              autofocus: true,
              onChanged: (_) => _changed(() {}),
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(isDense: true, hintText: 'Type your answer'),
            ),
          ),
      ]),
    );
  }

  Widget _answer(BuildContext context, PlanQuestion q, String a) {
    final c = StudioColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: '${q.question} ', style: TextStyle(color: c.text2)),
          TextSpan(text: a.trim().isEmpty ? '—' : a.trim(), style: const TextStyle(fontWeight: FontWeight.w500)),
        ]),
        style: const TextStyle(fontSize: 12, height: 1.45),
      ),
    );
  }
}
