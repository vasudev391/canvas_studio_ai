import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../view_model/welcome_view_model.dart';

/// New chat: describe a screen, or go to screenshot / SRS input.
class WelcomeView extends ConsumerStatefulWidget {
  const WelcomeView({super.key});
  @override
  ConsumerState<WelcomeView> createState() => _WelcomeViewState();
}

class _WelcomeViewState extends ConsumerState<WelcomeView> {
  final _prompt = TextEditingController();

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final id = await ref.read(welcomeViewModelProvider.notifier).start(_prompt.text);
    if (id != null && mounted) context.go(Routes.chat(id));
  }

  String _greeting() {
    final h = DateTime.now().hour;
    return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final vm = ref.watch(welcomeViewModelProvider);
    final user = ref.watch(sessionViewModelProvider.select((s) => s.user));
    final projects = ref.watch(projectsViewModelProvider);
    final active = ref.watch(activeProjectProvider);
    final chats = [...?ref.watch(chatsViewModelProvider).value]..sort((a, b) => b.updated.compareTo(a.updated));

    return PageBody(maxWidth: 780, children: [
      SizedBox(height: MediaQuery.sizeOf(context).height > 800 ? 40 : 8),
      MonoLabel('${_greeting()}, ${user?.name.split(' ').first ?? ''}'),
      const SizedBox(height: 8),
      const Text('What screen do you need?', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w600)),
      const SizedBox(height: 18),
      Container(
        decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(10)),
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
                  on: vm.mode == m,
                  onTap: () => ref.read(welcomeViewModelProvider.notifier).setMode(m),
                ),
              ]),
            ),
          ),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: switch (vm.mode) {
              InputKind.prompt => Padding(
                  key: const ValueKey('p'),
                  padding: const EdgeInsets.all(16),
                  child: CallbackShortcuts(
                    bindings: {
                      const SingleActivator(LogicalKeyboardKey.enter, control: true): _start,
                      const SingleActivator(LogicalKeyboardKey.enter, meta: true): _start,
                    },
                    child: TextField(
                      controller: _prompt,
                      autofocus: true,
                      minLines: 4,
                      maxLines: 8,
                      style: const TextStyle(fontSize: 15, height: 1.6),
                      decoration: InputDecoration(
                        labelText: 'Describe the screen',
                        alignLabelWithHint: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: 'A mutual fund details screen with fund information, NAV, invested amount, current value, returns and an Invest button.',
                        hintMaxLines: 3,
                        hintStyle: TextStyle(color: c.text3, fontSize: 15),
                      ),
                    ),
                  ),
                ),
              InputKind.screenshot => _DropZone(key: const ValueKey('s'), title: 'Upload a screenshot or design reference', sub: 'PNG, JPG · the AI maps it onto your widgets', onTap: () => context.go(Routes.screenshot)),
              InputKind.srs => _DropZone(key: const ValueKey('r'), title: 'Upload an SRS / BRD document', sub: 'PDF, DOCX, TXT · screens are extracted for you to pick', onTap: () => context.go(Routes.srs)),
            },
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
            child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                _ProjectPicker(),
                const SizedBox(width: 10),
                if (active != null)
                  Flexible(child: Text('${active.widgetCount} widgets · ${active.stateManagement}', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.text3))),
              ]),
              if (vm.mode == InputKind.prompt)
                StudioButton(label: 'Generate UI', kind: BtnKind.primary, busy: vm.starting, onPressed: projects.hasValue ? _start : null, tooltip: 'Ctrl/⌘ + Enter'),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final s in const ['Login with OTP', 'SIP calculator', 'Transaction history with filters', 'Goal planner'])
          ActionChip(
            label: Text(s, style: TextStyle(fontSize: 12, color: c.text2)),
            backgroundColor: Colors.transparent,
            side: BorderSide(color: c.line),
            shape: const StadiumBorder(),
            onPressed: () {
              ref.read(welcomeViewModelProvider.notifier).setMode(InputKind.prompt);
              _prompt.text = 'Create a $s screen';
            },
          ),
      ]),
      const SizedBox(height: 40),
      LayoutBuilder(builder: (context, box) {
        final recentProjects = _RecentList(
          title: 'Recent projects',
          action: ('Manage', () => context.go(Routes.projects)),
          rows: [
            for (final p in projects.value ?? const <ReferenceProject>[])
              (Diamond(active: p.id == active?.id), p.name, '${p.widgetCount} w', () => context.go(Routes.analysis(p.id))),
          ],
          loading: projects.isLoading,
        );
        final recentChats = _RecentList(
          title: 'Recent chats',
          action: ('All', () => context.go(Routes.history)),
          rows: [
            for (final ch in chats.where((c) => !c.archived).take(4))
              (null, ch.title, ch.current == null ? '—' : 'REV ${ch.current!.id} · ${timeAgo(ch.updated)}', () => context.go(Routes.chat(ch.id))),
          ],
          loading: chats.isEmpty && ref.watch(chatsViewModelProvider).isLoading,
        );
        if (box.maxWidth < 560) return Column(children: [recentProjects, const SizedBox(height: 28), recentChats]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: recentProjects),
          const SizedBox(width: 32),
          Expanded(child: recentChats),
        ]);
      }),
    ]);
  }
}

class _ModeTab extends StatelessWidget {
  const _ModeTab({required this.label, required this.on, required this.onTap});
  final String label;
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
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? c.accent : Colors.transparent, width: 2))),
          child: Text(label, style: TextStyle(color: on ? c.text : c.text3)),
        ),
      ),
    );
  }
}

class _DropZone extends StatelessWidget {
  const _DropZone({super.key, required this.title, required this.sub, required this.onTap});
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
            Icon(Icons.upload_file_outlined, color: c.text2),
            const SizedBox(height: 8),
            Text(title, style: TextStyle(color: c.text2)),
            const SizedBox(height: 4),
            Text(sub, style: TextStyle(fontSize: 11, color: c.text3)),
          ]),
        ),
      ),
    );
  }
}

class _ProjectPicker extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final list = ref.watch(projectsViewModelProvider).value ?? const <ReferenceProject>[];
    final active = ref.watch(activeProjectProvider);
    return PopupMenuButton<String>(
      tooltip: 'Reference project',
      onSelected: (id) => ref.read(activeProjectIdProvider.notifier).set(id),
      itemBuilder: (_) => [
        for (final p in list)
          PopupMenuItem(value: p.id, child: Row(children: [Diamond(active: p.id == active?.id), const SizedBox(width: 10), Text(p.name)])),
      ],
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(border: Border.all(color: c.reference.withAlpha(110)), borderRadius: BorderRadius.circular(6)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Diamond(size: 7),
          const SizedBox(width: 8),
          Text('Reference: ', style: TextStyle(fontSize: 12, color: c.reference)),
          Text(active?.name ?? '…', style: mono(context, color: c.text)),
          Icon(Icons.expand_more, size: 16, color: c.text3),
        ]),
      ),
    );
  }
}

class _RecentList extends StatelessWidget {
  const _RecentList({required this.title, required this.action, required this.rows, this.loading = false});
  final String title;
  final (String, VoidCallback) action;
  final List<(Widget?, String, String, VoidCallback)> rows;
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
      if (loading) const SkeletonLines(count: 3),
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
