import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../view_model/projects_view_model.dart';

/// Reference projects: import a local Flutter project, see analysis status.
class ProjectsView extends ConsumerStatefulWidget {
  const ProjectsView({super.key});
  @override
  ConsumerState<ProjectsView> createState() => _ProjectsViewState();
}

class _ProjectsViewState extends ConsumerState<ProjectsView> {
  final _path = TextEditingController(text: r'D:\work\flutter\partner_desk_web');

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final projects = ref.watch(projectsViewModelProvider);
    final vm = ref.read(projectsViewModelProvider.notifier);
    final active = ref.watch(activeProjectProvider);

    return PageBody(children: [
      const PageHeading(
        kicker: 'Projects',
        title: 'Reference projects',
        description: 'Every generated screen is traced over one of these. Add the Flutter projects whose widgets and theme you want reused.',
      ),
      const SizedBox(height: 28),
      LayoutBuilder(builder: (context, box) {
        final importPanel = Panel(
          title: 'Import a local Flutter project',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const MonoLabel('Project folder'),
            const SizedBox(height: 6),
            TextField(
              controller: _path,
              style: mono(context, color: c.text),
              decoration: const InputDecoration(hintText: r'/home/you/flutter/my_app'),
              onSubmitted: vm.import,
            ),
            const SizedBox(height: 8),
            Text('Must contain pubspec.yaml and lib/. The path is read by the Studio server.', style: TextStyle(fontSize: 12, color: c.text3)),
            const SizedBox(height: 14),
            StudioButton(label: 'Import & analyse', kind: BtnKind.primary, onPressed: () => vm.import(_path.text)),
          ]),
        );
        final registryPanel = Panel(
          dashed: true,
          title: 'Add a registered NJGroup project',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const MonoLabel('Search the company registry'),
            const SizedBox(height: 6),
            const TextField(decoration: InputDecoration(hintText: 'e.g. investor_app')),
            const SizedBox(height: 8),
            Text('Projects already analysed by a teammate open with their design-system profile.', style: TextStyle(fontSize: 12, color: c.text3)),
          ]),
        );
        if (box.maxWidth < 760) return Column(children: [importPanel, const SizedBox(height: 16), registryPanel]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: importPanel),
          const SizedBox(width: 16),
          Expanded(child: registryPanel),
        ]);
      }),
      const SizedBox(height: 28),
      projects.when(
        loading: () => const SkeletonLines(count: 4, height: 22),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(projectsViewModelProvider)),
        data: (list) => LayoutBuilder(
          builder: (context, box) => box.maxWidth < 760
              ? Column(children: [for (final p in list) _ProjectCard(project: p, active: p.id == active?.id)])
              : _ProjectTable(projects: list, activeId: active?.id),
        ),
      ),
    ]);
  }
}

Widget _status(BuildContext context, ReferenceProject p) {
  final c = StudioColors.of(context);
  return switch (p.status) {
    AnalysisStatus.analysed => StatusText('Analysed', c.success),
    AnalysisStatus.stale => StatusText('Changed since scan', c.warning),
    AnalysisStatus.analysing => Row(children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: p.progress),
              duration: const Duration(milliseconds: 250),
              builder: (_, v, __) => LinearProgressIndicator(value: v, minHeight: 4, color: c.accent, backgroundColor: c.line),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text('${(p.progress * 100).round()}%', style: mono(context, size: 11)),
      ]),
  };
}

class _ProjectTable extends ConsumerWidget {
  const _ProjectTable({required this.projects, required this.activeId});
  final List<ReferenceProject> projects;
  final String? activeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final vm = ref.read(projectsViewModelProvider.notifier);
    TableRow header() => TableRow(
          decoration: BoxDecoration(color: c.bg1, border: Border(bottom: BorderSide(color: c.line))),
          children: [for (final h in const ['Project', 'Flutter', 'Widgets', 'Analysis', 'Chats', '']) Padding(padding: const EdgeInsets.all(12), child: MonoLabel(h.isEmpty ? ' ' : h))],
        );
    return Container(
      decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
      clipBehavior: Clip.antiAlias,
      child: Table(
        columnWidths: const {0: FlexColumnWidth(2.6), 1: FlexColumnWidth(1.4), 2: FlexColumnWidth(1), 3: FlexColumnWidth(2), 4: FlexColumnWidth(0.8), 5: FlexColumnWidth(1.2)},
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          header(),
          for (final p in projects)
            TableRow(
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line.withAlpha(120)))),
              children: [
                InkWell(
                  onTap: p.status == AnalysisStatus.analysing ? null : () => context.go(Routes.analysis(p.id)),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(children: [
                      Diamond(active: p.id == activeId),
                      const SizedBox(width: 12),
                      Flexible(child: Text(p.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500))),
                    ]),
                  ),
                ),
                Padding(padding: const EdgeInsets.all(12), child: Text('${p.flutterVersion} · ${p.stateManagement}', style: mono(context))),
                Padding(padding: const EdgeInsets.all(12), child: Text('${p.widgetCount}', style: mono(context, color: c.text))),
                Padding(padding: const EdgeInsets.all(12), child: _status(context, p)),
                Padding(padding: const EdgeInsets.all(12), child: Text('${p.chatCount}', style: mono(context, color: c.text))),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: p.id == activeId
                      ? Text('ACTIVE', style: mono(context, size: 11, color: c.reference))
                      : p.status == AnalysisStatus.stale
                          ? StudioButton(label: 'Re-scan', dense: true, kind: BtnKind.ghost, onPressed: () => vm.rescan(p.id))
                          : StudioButton(label: 'Set active', dense: true, kind: BtnKind.ghost, onPressed: p.status == AnalysisStatus.analysing ? null : () => ref.read(activeProjectIdProvider.notifier).set(p.id)),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Phone/tablet version of a table row.
class _ProjectCard extends ConsumerWidget {
  const _ProjectCard({required this.project, required this.active});
  final ReferenceProject project;
  final bool active;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final p = project;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: p.status == AnalysisStatus.analysing ? null : () => context.go(Routes.analysis(p.id)),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: c.bg1, border: Border.all(color: active ? c.reference.withAlpha(120) : c.line), borderRadius: BorderRadius.circular(8)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Diamond(active: active),
              const SizedBox(width: 10),
              Expanded(child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis)),
              if (active) Text('ACTIVE', style: mono(context, size: 10, color: c.reference)),
            ]),
            const SizedBox(height: 8),
            Text('${p.flutterVersion} · ${p.stateManagement} · ${p.widgetCount} widgets · ${p.chatCount} chats', style: mono(context, size: 11)),
            const SizedBox(height: 10),
            _status(context, p),
            if (!active && p.status != AnalysisStatus.analysing) ...[
              const SizedBox(height: 10),
              StudioButton(label: 'Set active', dense: true, onPressed: () => ref.read(activeProjectIdProvider.notifier).set(p.id)),
            ],
          ]),
        ),
      ),
    );
  }
}
