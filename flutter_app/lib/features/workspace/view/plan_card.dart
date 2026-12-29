import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../view_model/workspace_view_model.dart';
import 'chat_text.dart';

/// The model's answer to a request, written as a chat message: what each part
/// of the files says, what it understood, the screens it would make, and
/// questions. Nothing is built until "Start building" (or a typed start / yes).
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
  void initState() {
    super.initState();
    // This card is rebuilt after a failed build: show what was picked before.
    final before = ref.read(workspaceViewModelProvider(widget.chatId).notifier).draftedAnswers(widget.index) ?? widget.plan.answers;
    for (final (i, q) in widget.plan.questions.indexed) {
      final a = i < before.length ? before[i].trim() : '';
      if (a.isEmpty) continue;
      if (q.options.contains(a)) {
        answers[i] = a;
      } else {
        typing[i] = true;
        other[i].text = a;
      }
    }
  }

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
    Widget body(String text) => ChatText(text);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!open)
          Row(children: [
            Icon(p.waiting ? Icons.history : Icons.check_circle_outline, size: 14, color: p.waiting ? c.text3 : c.success),
            const SizedBox(width: 6),
            Expanded(child: Text(p.waiting ? 'Updated below' : 'Approved', style: TextStyle(fontSize: 12, color: c.text3))),
          ]),
        if (p.findings.isNotEmpty) ...[
          body('I read ${p.findings.length == 1 ? 'your file' : 'your files part by part'}. Here is what I found:'),
          for (final f in p.findings) Padding(padding: const EdgeInsets.only(top: 12), child: body('**${f.title}**\n${f.text}')),
          const SizedBox(height: 14),
        ],
        body(p.summary),
        if (p.files.isNotEmpty)
          section(
            'What each file asks for',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final f in p.files)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: f.title, style: const TextStyle(fontWeight: FontWeight.w500)),
                    if (f.text.isNotEmpty) TextSpan(text: ' — ${f.text}', style: TextStyle(color: c.text2)),
                  ]), style: const TextStyle(fontSize: 13, height: 1.45)),
                ),
            ]),
          ),
        if ((p.findings.isEmpty || p.files.isNotEmpty) && p.fromDocs.isNotEmpty) section(p.files.isEmpty ? 'From your document' : 'All files together', body(p.fromDocs)),
        if (p.fromImages.isNotEmpty) section('From your picture', body(p.fromImages)),
        if (p.screens.isNotEmpty)
          section(
            p.screens.length == 1 ? 'The screen I would make' : 'The ${p.screens.length} screens I would make',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final (i, s) in p.screens.indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: '${i + 1}. ${s.name}', style: const TextStyle(fontWeight: FontWeight.w500)),
                    if (s.purpose.isNotEmpty) TextSpan(text: ' — ${s.purpose}', style: TextStyle(color: c.text2)),
                    if (s.from.isNotEmpty) TextSpan(text: ' · from ${s.from}', style: TextStyle(color: c.text3)),
                    if (open && p.built.contains(i)) TextSpan(text: '  ✓ ready', style: TextStyle(color: c.success)),
                  ]), style: const TextStyle(fontSize: 13, height: 1.45)),
                ),
            ]),
          ),
        if (p.approach.isNotEmpty) section('How I’ll design it', body(p.approach)),
        if (p.assumptions.isNotEmpty) section('What I assumed', body([for (final a in p.assumptions) '- $a'].join('\n'))),
        if (p.questions.isNotEmpty)
          section(
            open ? 'My questions (pick, or answer in the chat)' : p.waiting ? 'Questions' : 'Your answers',
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, q) in p.questions.indexed) open ? _question(context, i, q) : _answer(context, q, i < p.answers.length ? p.answers[i] : ''),
            ]),
          ),
        if (open) ...[
          const SizedBox(height: 14),
          Text(
            p.built.isNotEmpty
                ? '${p.built.length} of ${p.screens.length} screens are ready. Shall I go on?'
                : p.screens.length > 1
                    ? 'Shall I make the UI for all ${p.screens.length} screens?'
                    : 'Is this right? Shall I start building?',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            '${p.questions.isEmpty ? '' : '$answered of ${p.questions.length} answered. '}Type “start” when you’re happy. Until then, ask me anything or tell me what to change${p.screens.length > 1 && p.built.isEmpty ? ', for example “only ${p.screens.first.name}”' : ''}.',
            style: TextStyle(fontSize: 12, color: c.text3, height: 1.4),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: StudioButton(
              label: p.built.isEmpty ? 'Start building' : 'Go on',
              icon: Icons.play_arrow_rounded,
              kind: BtnKind.primary,
              dense: true,
              busy: generating,
              onPressed: generating ? null : () => ref.read(workspaceViewModelProvider(widget.chatId).notifier).approve(widget.index, _final),
            ),
          ),
        ],
      ]);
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
              autofocus: other[i].text.isEmpty,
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
