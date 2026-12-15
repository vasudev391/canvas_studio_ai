import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/attachment_chip.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../../data/sources/key_value_store.dart';
import '../../ai_model/view/model_picker.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../collab/view_model/collab_view_models.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../view_model/welcome_view_model.dart';

/// New chat: describe a screen, attach files, or go to screenshot / SRS.
class WelcomeView extends ConsumerStatefulWidget {
  const WelcomeView({super.key});
  @override
  ConsumerState<WelcomeView> createState() => _WelcomeViewState();
}

class _WelcomeViewState extends ConsumerState<WelcomeView> {
  final _prompt = TextEditingController();
  String _category = 'All';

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
    final id = await ref.read(welcomeViewModelProvider.notifier).start(_prompt.text);
    if (id != null && mounted) {
      _prompt.clear();
      context.go(Routes.chat(id));
    }
  }

  String _greeting() {
    final h = DateTime.now().hour;
    return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final vm = ref.watch(welcomeViewModelProvider);
    final notifier = ref.read(welcomeViewModelProvider.notifier);
    final user = ref.watch(sessionViewModelProvider.select((s) => s.user));
    final projects = ref.watch(projectsViewModelProvider);
    final active = ref.watch(activeProjectProvider);
    final chats = [...?ref.watch(chatsViewModelProvider).value]..sort((a, b) => b.updated.compareTo(a.updated));
    final models = ref.watch(aiModelsViewModelProvider);
    final noModel = models.hasValue && models.value?.active == null;
    final hasText = _prompt.text.trim().isNotEmpty || vm.attachments.isNotEmpty;
    final canStart = hasText && !noModel;
    final variant = ref.watch(homeVariantProvider).value ?? HomeVariant.focused;
    final liveChats = chats.where((c) => !c.archived).toList();
    final projectList = projects.value ?? const <ReferenceProject>[];

    void useExample(_Example e) {
      notifier.setMode(InputKind.prompt);
      _prompt.text = e.prompt;
      _prompt.selection = TextSelection.collapsed(offset: _prompt.text.length);
    }

    final greeting = MonoLabel('${_greeting()}${user == null ? '' : ', ${user.name.split(' ').first}'}');
    final title = Text('What screen do you need?',
        textAlign: variant == HomeVariant.launchpad ? TextAlign.center : TextAlign.start,
        style: TextStyle(fontSize: variant == HomeVariant.launchpad ? 38 : 32, fontWeight: FontWeight.w600, height: 1.15));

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
                      minLines: switch (variant) { HomeVariant.launchpad => 3, HomeVariant.command => 9, HomeVariant.gallery => 2, _ => 5 },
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
            InputKind.screenshot => _DropZone(key: const ValueKey('s'), icon: Icons.add_photo_alternate_outlined, title: 'Upload a screenshot or design reference', sub: 'PNG, JPG, WEBP · the AI rebuilds it', onTap: () => context.go(Routes.screenshot)),
            InputKind.srs => _DropZone(key: const ValueKey('r'), icon: Icons.description_outlined, title: 'Upload an SRS / BRD document', sub: 'PDF, Word, Excel, PowerPoint, TXT · screens are found for you', onTap: () => context.go(Routes.srs)),
          },
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (vm.mode == InputKind.prompt) StudioButton(label: 'Attach', icon: Icons.attach_file, dense: true, kind: BtnKind.ghost, onPressed: notifier.pickFiles, tooltip: 'Images, PDF, Word, Excel, PowerPoint, text…'),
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
                tooltip: noModel ? 'Set up an AI model first' : hasText ? 'Ctrl/⌘ + Enter' : 'Describe the screen first',
              ),
          ]),
        ),
      ]),
    );

    final notice = noModel ? _ModelNotice(onSetUp: () => context.go(Routes.aiModels)) : null;

    final chips = Wrap(spacing: 8, runSpacing: 8, alignment: variant == HomeVariant.launchpad ? WrapAlignment.center : WrapAlignment.start, children: [
      for (final e in _examples.take(4))
        ActionChip(
          avatar: Icon(e.icon, size: 16, color: c.text2),
          label: Text(e.name, style: TextStyle(fontSize: 13, color: c.text2)),
          backgroundColor: Colors.transparent,
          side: BorderSide(color: c.lineStrong),
          shape: const StadiumBorder(),
          onPressed: () => useExample(e),
        ),
    ]);

    final recentChats = _RecentList(
      title: 'Recent chats',
      action: ('All chats', () => context.go(Routes.history)),
      empty: 'Your chats will appear here.',
      rows: [
        for (final ch in liveChats.take(5))
          (null, ch.title, ch.current == null ? timeAgo(ch.updated) : 'REV ${ch.current!.id} · ${timeAgo(ch.updated)}', () => context.go(Routes.chat(ch.id))),
      ],
      loading: ref.watch(chatsViewModelProvider).isLoading,
    );
    final recentProjects = _RecentList(
      title: 'Reference projects',
      action: ('Import', () => context.go(Routes.projects)),
      empty: 'None yet. Import your Flutter project so new screens use its colours and widgets.',
      rows: [
        for (final p in projectList) (Diamond(active: p.id == active?.id), p.name, '${p.widgetCount} widgets', () => context.go(Routes.analysis(p.id))),
      ],
      loading: projects.isLoading,
    );
    // Only lists that have something in them; first-time users get the steps instead.
    final lists = <Widget>[if (liveChats.isNotEmpty) recentChats, if (projectList.isNotEmpty) recentProjects];

    final h = MediaQuery.sizeOf(context).height;
    switch (variant) {
      case HomeVariant.focused:
        return PageBody(maxWidth: 820, children: [
          SizedBox(height: h > 800 ? 48 : 12),
          greeting,
          const SizedBox(height: 10),
          title,
          const SizedBox(height: 22),
          if (notice != null) ...[notice, const SizedBox(height: 12)],
          input,
          const SizedBox(height: 14),
          chips,
          const SizedBox(height: 44),
          if (lists.isEmpty) const _HowItWorks() else ..._spaced(lists, 28),
        ]);
      case HomeVariant.split:
        return PageBody(maxWidth: 1240, children: [
          SizedBox(height: h > 800 ? 40 : 12),
          LayoutBuilder(builder: (context, box) {
            final main = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              greeting,
              const SizedBox(height: 10),
              title,
              const SizedBox(height: 22),
              if (notice != null) ...[notice, const SizedBox(height: 12)],
              input,
              const SizedBox(height: 32),
              if (lists.isEmpty) const _HowItWorks(compact: true) else ..._spaced(lists, 28),
            ]);
            final side = _ExamplePanel(onPick: useExample);
            if (box.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [main, const SizedBox(height: 32), side]);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 3, child: main),
              const SizedBox(width: 40),
              Expanded(flex: 2, child: Padding(padding: const EdgeInsets.only(top: 34), child: side)),
            ]);
          }),
        ]);
      case HomeVariant.launchpad:
        final sub = Text('Describe it, upload a screenshot or an SRS. Approve the plan, get a working screen.', style: TextStyle(fontSize: 15, color: c.text2));
        return PageBody(maxWidth: 1440, children: [
          SizedBox(height: h > 800 ? 24 : 8),
          LayoutBuilder(builder: (context, box) {
            final head = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [greeting, const SizedBox(height: 8), title, const SizedBox(height: 6), sub]);
            if (box.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, const SizedBox(height: 16), const _StepStrip()]);
            return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(child: head), const SizedBox(width: 24), const _StepStrip()]);
          }),
          const SizedBox(height: 20),
          if (notice != null) ...[notice, const SizedBox(height: 12)],
          input,
          const SizedBox(height: 28),
          Row(children: [
            const Expanded(child: MonoLabel('Start from an example')),
            Text('Click one to fill in the request', style: TextStyle(fontSize: 12, color: c.text3)),
          ]),
          const SizedBox(height: 12),
          _ExampleGrid(onPick: useExample, wide: true),
          const SizedBox(height: 32),
          LayoutBuilder(builder: (context, box) {
            final left = _Panel(
              title: 'Recent chats',
              action: ('All chats', () => context.go(Routes.history)),
              emptyIcon: Icons.chat_bubble_outline,
              empty: 'No chats yet. Your first request starts one.',
              rows: [
                for (final ch in liveChats.take(5))
                  (null, ch.title, ch.current == null ? timeAgo(ch.updated) : 'REV ${ch.current!.id} · ${timeAgo(ch.updated)}', () => context.go(Routes.chat(ch.id))),
              ],
            );
            final right = _Panel(
              title: 'Reference projects',
              action: ('Import', () => context.go(Routes.projects)),
              emptyIcon: Icons.folder_open_outlined,
              empty: 'Import your Flutter project so new screens use its colours and widgets.',
              emptyButton: ('Import a project', () => context.go(Routes.projects)),
              rows: [
                for (final p in projectList) (Diamond(active: p.id == active?.id), p.name, '${p.widgetCount} widgets', () => context.go(Routes.analysis(p.id))),
              ],
            );
            if (box.maxWidth < 760) return Column(children: [left, const SizedBox(height: 16), right]);
            return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: left), const SizedBox(width: 16), Expanded(child: right)]));
          }),
        ]);
      case HomeVariant.command:
        final sub = Text('Describe it, upload a screenshot or an SRS. Approve the plan, get a working screen.', style: TextStyle(fontSize: 15, color: c.text2));
        return PageBody(maxWidth: 1440, children: [
          SizedBox(height: h > 800 ? 24 : 8),
          LayoutBuilder(builder: (context, box) {
            final main = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              greeting,
              const SizedBox(height: 8),
              title,
              const SizedBox(height: 6),
              sub,
              const SizedBox(height: 18),
              if (notice != null) ...[notice, const SizedBox(height: 12)],
              input,
              const SizedBox(height: 16),
              const _StepStrip(),
              const SizedBox(height: 20),
              _panel(context, recent: false, rows: liveChats, projectList: projectList, active: active),
            ]);
            final side = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _ExampleList(onPick: useExample),
              const SizedBox(height: 16),
              _panel(context, recent: true, rows: liveChats, projectList: projectList, active: active),
            ]);
            if (box.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [main, const SizedBox(height: 24), side]);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 7, child: main),
              const SizedBox(width: 24),
              Expanded(flex: 4, child: side),
            ]);
          }),
        ]);
      case HomeVariant.gallery:
        final cats = ['All', ...{for (final e in _examples) e.category}];
        final shown = [for (final e in _examples) if (_category == 'All' || e.category == _category) e];
        return PageBody(maxWidth: 1440, children: [
          SizedBox(height: h > 800 ? 20 : 8),
          LayoutBuilder(builder: (context, box) {
            final head = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [greeting, const SizedBox(height: 8), title]);
            if (box.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [head, const SizedBox(height: 12), const _StepStrip()]);
            return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [Expanded(child: head), const SizedBox(width: 24), const _StepStrip()]);
          }),
          const SizedBox(height: 16),
          if (notice != null) ...[notice, const SizedBox(height: 12)],
          input,
          const SizedBox(height: 24),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Padding(padding: EdgeInsets.only(right: 6), child: Text('Templates', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
            for (final k in cats)
              ChoiceChip(
                label: Text(k, style: TextStyle(fontSize: 13, color: _category == k ? c.onAccent : c.text2)),
                selected: _category == k,
                showCheckmark: false,
                selectedColor: c.accent,
                backgroundColor: Colors.transparent,
                side: BorderSide(color: _category == k ? c.accent : c.lineStrong),
                shape: const StadiumBorder(),
                onSelected: (_) => setState(() => _category = k),
              ),
          ]),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (context, box) {
            final cols = box.maxWidth >= 1100 ? 4 : box.maxWidth >= 720 ? 3 : box.maxWidth >= 480 ? 2 : 1;
            final w = (box.maxWidth - 14 * (cols - 1)) / cols;
            return Wrap(spacing: 14, runSpacing: 14, children: [
              for (final e in shown) SizedBox(width: w, child: _TemplateCard(e: e, index: _examples.indexOf(e), onTap: () => useExample(e))),
            ]);
          }),
          const SizedBox(height: 28),
          LayoutBuilder(builder: (context, box) {
            final left = _panel(context, recent: true, rows: liveChats, projectList: projectList, active: active);
            final right = _panel(context, recent: false, rows: liveChats, projectList: projectList, active: active);
            if (box.maxWidth < 760) return Column(children: [left, const SizedBox(height: 16), right]);
            return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: left), const SizedBox(width: 16), Expanded(child: right)]));
          }),
        ]);
    }
  }

  Widget _panel(BuildContext context, {required bool recent, required List<Chat> rows, required List<ReferenceProject> projectList, ReferenceProject? active}) => recent
      ? _Panel(
          title: 'Recent chats',
          action: ('All chats', () => context.go(Routes.history)),
          emptyIcon: Icons.chat_bubble_outline,
          empty: 'No chats yet. Your first request starts one.',
          rows: [
            for (final ch in rows.take(5))
              (null, ch.title, ch.current == null ? timeAgo(ch.updated) : 'REV ${ch.current!.id} · ${timeAgo(ch.updated)}', () => context.go(Routes.chat(ch.id))),
          ],
        )
      : _Panel(
          title: 'Reference projects',
          action: ('Import', () => context.go(Routes.projects)),
          emptyIcon: Icons.folder_open_outlined,
          empty: 'Import your Flutter project so new screens use its colours and widgets.',
          emptyButton: ('Import a project', () => context.go(Routes.projects)),
          rows: [
            for (final p in projectList) (Diamond(active: p.id == active?.id), p.name, '${p.widgetCount} widgets', () => context.go(Routes.analysis(p.id))),
          ],
        );

  List<Widget> _spaced(List<Widget> items, double gap) => [
        for (final (i, w) in items.indexed) ...[if (i > 0) SizedBox(height: gap), w],
      ];
}

/// Which home layout to show. Preview only: read from 'nj.variant' (a, b or c).
enum HomeVariant { focused, split, launchpad, command, gallery }

final homeVariantProvider = FutureProvider<HomeVariant>((ref) async {
  final v = await PrefsStore().getString('nj.variant');
  return switch (v) { 'b' => HomeVariant.split, 'c' => HomeVariant.launchpad, 'c2' => HomeVariant.command, 'c3' => HomeVariant.gallery, _ => HomeVariant.focused };
});

class _Example {
  const _Example(this.name, this.detail, this.icon, this.prompt, this.category);
  final String name;
  final String category;
  final String detail;
  final IconData icon;
  final String prompt;
}

const _examples = [
  _Example('Login with OTP', 'Phone number, 6-digit code, resend timer', Icons.lock_outline,
      'A login screen with OTP: phone number field, Send OTP button, then a 6-digit code entry with a resend timer and an error state for a wrong code.', 'Onboarding'),
  _Example('SIP calculator', 'Amount, years, return, growth chart', Icons.calculate_outlined,
      'A SIP calculator: monthly amount, number of years and expected return as sliders, with the invested amount, gains and total value, and a growth chart.', 'Investing'),
  _Example('Transaction history', 'Filters by date, type and amount', Icons.receipt_long_outlined,
      'A transaction history screen: list grouped by date, filters for date range, type and amount, a search box and an empty state.', 'Payments'),
  _Example('Goal planner', 'Target amount, date and monthly saving', Icons.flag_outlined,
      'A goal planner: pick a goal, set the target amount and date, and see the monthly saving needed with a progress ring.', 'Investing'),
  _Example('Portfolio dashboard', 'Total value, day change, holdings list', Icons.pie_chart_outline,
      'A portfolio dashboard: total value and day change at the top, an allocation donut, and a holdings list with gain or loss per fund.', 'Dashboards'),
  _Example('KYC onboarding', 'PAN, Aadhaar, selfie, 4 steps', Icons.badge_outlined,
      'A 4-step KYC onboarding flow: PAN, Aadhaar with OTP, selfie capture and review, with a progress bar and clear error messages.', 'Onboarding'),
  _Example('Fund details', 'NAV chart, returns, risk, Invest button', Icons.show_chart,
      'A mutual fund details screen: NAV chart with 1M/1Y/5Y tabs, returns, risk level, fund manager, expense ratio and a sticky Invest button.', 'Investing'),
  _Example('Bill payments', 'Billers, saved cards, payment status', Icons.payments_outlined,
      'A bill payments screen: categories of billers, saved billers, amount due, pay with a saved card and a success or failure status.', 'Payments'),
];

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

class _HowItWorks extends StatelessWidget {
  const _HowItWorks({this.compact = false});
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    const steps = [
      (Icons.edit_note, 'Describe', 'Type what you need, or upload a screenshot or an SRS.'),
      (Icons.checklist, 'Approve the plan', 'The AI lists the screens and asks what is unclear.'),
      (Icons.phone_iphone, 'Get the screen', 'Preview it on phone, tablet and desktop, then refine.'),
    ];
    Widget step(int i) => Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c.accent.withAlpha(30), shape: BoxShape.circle),
                child: Text('${i + 1}', style: TextStyle(fontWeight: FontWeight.w600, color: c.accent)),
              ),
              const SizedBox(width: 10),
              Icon(steps[i].$1, size: 18, color: c.text2),
            ]),
            const SizedBox(height: 12),
            Text(steps[i].$2, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
            const SizedBox(height: 4),
            Text(steps[i].$3, style: TextStyle(fontSize: 13, height: 1.45, color: c.text2)),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const MonoLabel('How it works'),
      const SizedBox(height: 12),
      LayoutBuilder(builder: (context, box) {
        if (box.maxWidth < 600) return Column(children: [for (var i = 0; i < 3; i++) Padding(padding: const EdgeInsets.only(bottom: 10), child: step(i))]);
        return IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < 3; i++) ...[if (i > 0) const SizedBox(width: 12), Expanded(child: step(i))],
          ]),
        );
      }),
    ]);
  }
}

class _ExampleCard extends StatelessWidget {
  const _ExampleCard({required this.e, required this.onTap});
  final _Example e;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Material(
      color: c.bg1,
      shape: RoundedRectangleBorder(side: BorderSide(color: c.line), borderRadius: BorderRadius.circular(10)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: c.bg2, borderRadius: BorderRadius.circular(8)),
              child: Icon(e.icon, size: 20, color: c.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(e.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(e.detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.text2)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _ExamplePanel extends StatelessWidget {
  const _ExamplePanel({required this.onPick});
  final void Function(_Example) onPick;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const MonoLabel('Start from an example'),
        const SizedBox(height: 12),
        for (final e in _examples.take(4)) Padding(padding: const EdgeInsets.only(bottom: 10), child: _ExampleCard(e: e, onTap: () => onPick(e))),
      ]);
}

class _ExampleGrid extends StatelessWidget {
  const _ExampleGrid({required this.onPick, this.wide = false});
  final void Function(_Example) onPick;
  final bool wide;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final cols = wide && box.maxWidth >= 900 ? 4 : box.maxWidth >= 560 ? 2 : 1;
        final w = (box.maxWidth - 12 * (cols - 1)) / cols;
        return Wrap(spacing: 12, runSpacing: 12, children: [
          for (final e in wide ? _examples : _examples.take(4)) SizedBox(width: w, child: _ExampleCard(e: e, onTap: () => onPick(e))),
        ]);
      });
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

class _RecentList extends StatelessWidget {
  const _RecentList({required this.title, required this.action, required this.rows, required this.empty, this.loading = false});
  final String title;
  final (String, VoidCallback) action;
  final List<(Widget?, String, String, VoidCallback)> rows;
  final String empty;
  final bool loading;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
        child: Row(children: [
          Expanded(child: MonoLabel(title)),
          InkWell(onTap: action.$2, child: Text(action.$1, style: TextStyle(fontSize: 12, color: c.text3))),
        ]),
      ),
      if (loading) const SkeletonLines(count: 2),
      if (!loading && rows.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(empty, style: TextStyle(fontSize: 12, height: 1.5, color: c.text3))),
      for (final r in rows)
        InkWell(
          onTap: r.$4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line.withAlpha(140)))),
            child: Row(children: [
              if (r.$1 != null) ...[r.$1!, const SizedBox(width: 12)],
              Expanded(child: Text(r.$2, overflow: TextOverflow.ellipsis)),
              Text(r.$3, style: mono(context, size: 11, color: c.text3)),
            ]),
          ),
        ),
    ]);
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

/// A bordered list with a title, or a friendly empty state when there is nothing in it.
class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.action, required this.rows, required this.empty, required this.emptyIcon, this.emptyButton});
  final String title;
  final (String, VoidCallback) action;
  final List<(Widget?, String, String, VoidCallback)> rows;
  final String empty;
  final IconData emptyIcon;
  final (String, VoidCallback)? emptyButton;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
          child: Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))),
            StudioButton(label: action.$1, dense: true, kind: BtnKind.ghost, onPressed: action.$2),
          ]),
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
            child: Row(children: [
              Icon(emptyIcon, size: 28, color: c.text3),
              const SizedBox(width: 14),
              Expanded(child: Text(empty, style: TextStyle(fontSize: 14, height: 1.5, color: c.text2))),
              if (emptyButton != null) ...[const SizedBox(width: 12), StudioButton(label: emptyButton!.$1, dense: true, onPressed: emptyButton!.$2)],
            ]),
          ),
        for (final r in rows)
          InkWell(
            onTap: r.$4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line.withAlpha(140)))),
              child: Row(children: [
                if (r.$1 != null) ...[r.$1!, const SizedBox(width: 12)],
                Expanded(child: Text(r.$2, overflow: TextOverflow.ellipsis)),
                Text(r.$3, style: mono(context, size: 11, color: c.text3)),
              ]),
            ),
          ),
      ]),
    );
  }
}

/// Compact list of all examples, for a side column.
class _ExampleList extends StatelessWidget {
  const _ExampleList({required this.onPick});
  final void Function(_Example) onPick;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
          child: Row(children: [
            const Expanded(child: Text('Start from an example', style: TextStyle(fontWeight: FontWeight.w600))),
            Text('fills in the request', style: TextStyle(fontSize: 12, color: c.text3)),
          ]),
        ),
        for (final e in _examples)
          InkWell(
            onTap: () => onPick(e),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              child: Row(children: [
                Icon(e.icon, size: 18, color: c.accent),
                const SizedBox(width: 12),
                Text(e.name, style: const TextStyle(fontWeight: FontWeight.w500)),
                const SizedBox(width: 10),
                Expanded(child: Text(e.detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.text3))),
              ]),
            ),
          ),
        const SizedBox(height: 6),
      ]),
    );
  }
}

/// A template with a small wireframe of the screen it makes.
class _TemplateCard extends StatelessWidget {
  const _TemplateCard({required this.e, required this.index, required this.onTap});
  final _Example e;
  final int index;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Material(
      color: c.bg1,
      shape: RoundedRectangleBorder(side: BorderSide(color: c.line), borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(height: 128, color: c.bg2, alignment: Alignment.center, child: _Wireframe(kind: index % 4)),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Row(children: [
              Icon(e.icon, size: 18, color: c.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(e.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(e.detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.text2)),
                ]),
              ),
              Text(e.category, style: mono(context, size: 11, color: c.text3)),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// A tiny phone sketch: four layouts so the gallery does not look repeated.
class _Wireframe extends StatelessWidget {
  const _Wireframe({required this.kind});
  final int kind;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    Widget bar(double w, {double h = 6, Color? col}) => Container(width: w, height: h, decoration: BoxDecoration(color: col ?? c.lineStrong, borderRadius: BorderRadius.circular(3)));
    Widget box(double h, {Color? col}) => Container(height: h, decoration: BoxDecoration(color: col ?? c.line, borderRadius: BorderRadius.circular(4)));
    final accent = c.accent.withAlpha(150);
    final body = switch (kind) {
      0 => [bar(40), const SizedBox(height: 8), box(14), const SizedBox(height: 6), box(14), const Spacer(), box(14, col: accent)],
      1 => [box(26, col: c.accent.withAlpha(60)), const SizedBox(height: 6), Row(children: [Expanded(child: box(18)), const SizedBox(width: 4), Expanded(child: box(18))]), const SizedBox(height: 6), bar(30), const SizedBox(height: 4), bar(44)],
      2 => [Row(children: [bar(18, col: accent), const SizedBox(width: 4), bar(18), const SizedBox(width: 4), bar(18)]), const SizedBox(height: 8), for (var i = 0; i < 4; i++) ...[box(10), const SizedBox(height: 4)]],
      _ => [Center(child: Container(width: 34, height: 34, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: accent, width: 5)))), const SizedBox(height: 8), bar(48), const SizedBox(height: 4), bar(30), const Spacer(), box(12, col: accent)],
    };
    return Container(
      width: 70,
      height: 108,
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.lineStrong, width: 1.5), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: body),
    );
  }
}
