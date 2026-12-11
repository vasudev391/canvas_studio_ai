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
    final canStart = _prompt.text.trim().isNotEmpty || vm.attachments.isNotEmpty;

    return PageBody(maxWidth: 780, children: [
      SizedBox(height: MediaQuery.sizeOf(context).height > 800 ? 40 : 8),
      MonoLabel('${_greeting()}${user == null ? '' : ', ${user.name.split(' ').first}'}'),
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
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    CallbackShortcuts(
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
                          hintText: 'e.g. A mutual fund details screen with fund information, NAV, invested amount, current value, returns and an Invest button.',
                          hintMaxLines: 3,
                          hintStyle: TextStyle(color: c.text3, fontSize: 15),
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
                StudioButton(label: 'Generate UI', kind: BtnKind.primary, busy: vm.starting, onPressed: canStart ? _start : null, tooltip: 'Ctrl/⌘ + Enter'),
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
              notifier.setMode(InputKind.prompt);
              _prompt.text = 'Create a $s screen';
            },
          ),
      ]),
      const SizedBox(height: 40),
      LayoutBuilder(builder: (context, box) {
        final recentProjects = _RecentList(
          title: 'Reference projects',
          action: ('Import', () => context.go(Routes.projects)),
          empty: 'None yet. Import your Flutter project so new screens use its colours and widgets.',
          rows: [
            for (final p in projects.value ?? const <ReferenceProject>[])
              (Diamond(active: p.id == active?.id), p.name, '${p.widgetCount} widgets', () => context.go(Routes.analysis(p.id))),
          ],
          loading: projects.isLoading,
        );
        final recentChats = _RecentList(
          title: 'Recent chats',
          action: ('All', () => context.go(Routes.history)),
          empty: 'Your chats will appear here.',
          rows: [
            for (final ch in chats.where((c) => !c.archived).take(5))
              (null, ch.title, ch.current == null ? timeAgo(ch.updated) : 'REV ${ch.current!.id} · ${timeAgo(ch.updated)}', () => context.go(Routes.chat(ch.id))),
          ],
          loading: ref.watch(chatsViewModelProvider).isLoading,
        );
        if (box.maxWidth < 560) return Column(children: [recentChats, const SizedBox(height: 28), recentProjects]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: recentChats), const SizedBox(width: 32), Expanded(child: recentProjects)]);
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
            Text(sub, style: TextStyle(fontSize: 11, color: c.text3)),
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
