import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/di/providers.dart';
import '../../../core/monitoring/error_reporter.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../../services/file_service.dart';
import '../view_model/projects_view_model.dart';

/// Reference projects: import your Flutter project's Dart files so new
/// screens follow its colours, text styles and widgets.
class ProjectsView extends ConsumerStatefulWidget {
  const ProjectsView({super.key});
  @override
  ConsumerState<ProjectsView> createState() => _ProjectsViewState();
}

class _ProjectsViewState extends ConsumerState<ProjectsView> {
  final _name = TextEditingController();
  List<Attachment> files = [];
  bool busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final picked = await ref.read(fileServiceProvider).pick(kind: PickKind.any);
    if (!mounted || picked.isEmpty) return;
    final dart = picked.where((f) => f.extension == 'dart' || f.name == 'pubspec.yaml').toList();
    setState(() => files = [...files, ...dart]);
    if (dart.length < picked.length) showStudioSnack(context, '${picked.length - dart.length} file(s) skipped: only .dart and pubspec.yaml are read');
    if (_name.text.isEmpty) {
      final pub = dart.where((f) => f.name == 'pubspec.yaml').firstOrNull;
      final n = pub?.text == null ? null : RegExp(r'^name:\s*(\S+)', multiLine: true).firstMatch(pub!.text!)?.group(1);
      if (n != null) _name.text = n;
    }
  }

  Future<void> _import() async {
    setState(() => busy = true);
    try {
      final p = await ref.read(projectsViewModelProvider.notifier).import(name: _name.text, files: files);
      if (!mounted) return;
      setState(() {
        files = [];
        _name.clear();
      });
      showStudioSnack(context, 'Imported ${p.name}: ${p.widgetCount} widgets found');
      context.go(Routes.analysis(p.id));
    } catch (e, st) {
      reportError(e, st);
      if (mounted) showStudioSnack(context, '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final projects = ref.watch(projectsViewModelProvider);
    final active = ref.watch(activeProjectProvider);
    final dartCount = files.where((f) => f.extension == 'dart').length;

    return PageBody(children: [
      const PageHeading(
        kicker: 'Projects',
        title: 'Reference projects',
        description: 'New screens can follow one of your Flutter projects: its colours, text styles and widgets. Import the files that define them.',
      ),
      const SizedBox(height: 28),
      Panel(
        title: 'Import a Flutter project',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Choose the project’s theme, colour and shared-widget files (for example lib/theme/*.dart, lib/widgets/*.dart) and pubspec.yaml. You can choose many files at once.',
              style: TextStyle(fontSize: 12, height: 1.5, color: c.text2)),
          const SizedBox(height: 14),
          Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(width: 280, child: TextField(controller: _name, decoration: const InputDecoration(labelText: 'Project name', hintText: 'e.g. partner_desk_mobile'))),
            StudioButton(label: files.isEmpty ? 'Choose Dart files' : 'Add more files', icon: Icons.upload_file_outlined, onPressed: _choose),
            if (files.isNotEmpty) Text('$dartCount .dart file${dartCount == 1 ? '' : 's'}${files.any((f) => f.name == 'pubspec.yaml') ? ' + pubspec.yaml' : ''}', style: mono(context, color: c.text)),
            if (files.isNotEmpty) StudioButton(label: 'Clear', dense: true, kind: BtnKind.ghost, onPressed: () => setState(() => files = [])),
          ]),
          const SizedBox(height: 14),
          Align(alignment: Alignment.centerLeft, child: StudioButton(label: 'Import & analyse', kind: BtnKind.primary, busy: busy, onPressed: files.isEmpty ? null : _import)),
        ]),
      ),
      const SizedBox(height: 28),
      projects.when(
        loading: () => const SkeletonLines(count: 3, height: 22),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(projectsViewModelProvider)),
        data: (list) => list.isEmpty
            ? Padding(padding: const EdgeInsets.all(12), child: Text('No projects yet. Screens are generated in a clean, neutral style until you import one.', style: TextStyle(color: c.text3, height: 1.5)))
            : Column(children: [for (final p in list) _ProjectCard(project: p, active: p.id == active?.id)]),
      ),
    ]);
  }
}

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
        onTap: () => context.go(Routes.analysis(p.id)),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: active ? c.accentTint : c.bg1, border: Border.all(color: active ? c.reference.withAlpha(140) : c.line), borderRadius: BorderRadius.circular(8)),
          child: Row(children: [
            Diamond(active: active),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Text('${p.widgetCount} widgets · ${p.stateManagement} · ${p.path} · ${p.chatCount} chats', style: mono(context, size: 11), overflow: TextOverflow.ellipsis),
              ]),
            ),
            if (active)
              Text('ACTIVE', style: mono(context, size: 11, color: c.reference))
            else
              StudioButton(label: 'Use', dense: true, onPressed: () => ref.read(activeProjectIdProvider.notifier).set(p.id)),
            const SizedBox(width: 4),
            StudioIconButton(
              icon: Icons.delete_outline,
              tooltip: 'Remove project',
              size: 32,
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text('Remove ${p.name}?'),
                    content: const Text('Its design-system profile is deleted. Chats made with it stay.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                      FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
                    ],
                  ),
                );
                if (ok == true) await ref.read(projectsViewModelProvider.notifier).delete(p.id);
              },
            ),
          ]),
        ),
      ),
    );
  }
}
