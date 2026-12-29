import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/di/providers.dart';
import '../../../core/monitoring/error_reporter.dart';
import '../../../core/network/api_client.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../../services/file_service.dart';
import '../../../services/project_folder.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../view_model/projects_view_model.dart';
import 'git_dialog.dart';
import 'reference_picker.dart';

/// Asks first, then removes the project. Returns whether it is gone.
Future<bool> removeProject(BuildContext context, WidgetRef ref, ReferenceProject p) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Remove ${p.name}?'),
      content: const Text('Its saved design is deleted. Your code and the chats made with it stay.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    await ref.read(projectsViewModelProvider.notifier).delete(p.id);
    if (context.mounted) showStudioSnack(context, '${p.name} was removed');
    return true;
  } catch (e, st) {
    reportError(e, st);
    if (context.mounted) showStudioSnack(context, e is ApiException ? e.message : '$e');
    return false;
  }
}

/// Reads a project's folder or Git repository again and says what happened.
Future<void> refreshProject(BuildContext context, WidgetRef ref, String id) async {
  try {
    ReferenceProject? p;
    try {
      p = await ref.read(projectsViewModelProvider.notifier).refresh(id);
    } on ApiException catch (e) {
      if (e.statusCode != 403 || !context.mounted) rethrow;
      final token = await askForToken(context); // a private repository; tokens are not kept
      if (token == null || !context.mounted) return;
      p = await ref.read(projectsViewModelProvider.notifier).refresh(id, token: token);
    }
    if (p != null && context.mounted) showStudioSnack(context, '${p.name} is up to date: ${p.widgetCount} widgets found');
  } catch (e, st) {
    if (e is! FolderException) reportError(e, st);
    if (context.mounted) showStudioSnack(context, e is ApiException ? e.message : '$e');
  }
}

/// Reference projects: connect a Flutter project's folder so new screens
/// follow its colours, text sizes and widgets. [chatId]: the chat that asked.
class ProjectsView extends ConsumerStatefulWidget {
  const ProjectsView({super.key, this.chatId});
  final String? chatId;
  @override
  ConsumerState<ProjectsView> createState() => _ProjectsViewState();
}

class _ProjectsViewState extends ConsumerState<ProjectsView> {
  bool busy = false;

  void _added(ReferenceProject? p) {
    if (p == null || !mounted) return;
    showStudioSnack(context, 'Added ${p.name}: ${p.widgetCount} widgets found');
    context.go(Routes.analysis(p.id, chatId: widget.chatId));
  }

  Future<ReferenceProject?> _fromZip() async {
    final zip = (await ref.read(fileServiceProvider).choose(kind: PickKind.zip)).firstOrNull;
    return zip == null || !mounted ? null : ref.read(projectsViewModelProvider.notifier).addZip(zip);
  }

  Future<void> _add(Future<ReferenceProject?> Function() read) async {
    setState(() => busy = true);
    try {
      _added(await read());
    } catch (e, st) {
      if (e is! FolderException) reportError(e, st);
      if (mounted) showStudioSnack(context, e is ApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final projects = ref.watch(projectsViewModelProvider);
    final git = !ref.watch(appConfigProvider).localMode; // a browser alone can't copy a repository
    final chat = widget.chatId == null ? null : ref.watch(chatByIdProvider(widget.chatId!));
    final used = chat != null ? chat.projectId : ref.watch(activeProjectProvider)?.id;

    return PageBody(children: [
      PageHeading(
        kicker: chat == null ? 'Projects' : 'Projects · for your chat “${chat.title}”',
        title: 'Reference projects',
        description: 'Screens can follow one of your Flutter projects: its colours, text sizes, spacing and widgets.',
      ),
      const SizedBox(height: 28),
      Panel(
        title: 'Add a Flutter project or a design kit',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            'Choose the project’s main folder, or a .zip of it. All its modules are read together.\n'
            'Your code is read in this browser and never uploaded. Only colours, sizes and widget names are saved.\n'
            'A design kit (nj_design_kit) can be on its own or inside the project. Its rules and HTML examples are saved on the Studio server, so the AI can follow them.${git ? '\n'
                'From Git, the Studio server copies the repository, passes the Dart files to this browser and deletes its copy at once.' : ''}',
            style: TextStyle(fontSize: 12, height: 1.6, color: c.text2),
          ),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, children: [
            StudioButton(label: 'Choose folder', icon: Icons.folder_open_outlined, kind: BtnKind.primary, busy: busy, onPressed: busy ? null : () => _add(ref.read(projectsViewModelProvider.notifier).connect)),
            StudioButton(label: 'Choose .zip', icon: Icons.folder_zip_outlined, onPressed: busy ? null : () => _add(_fromZip)),
            if (git) StudioButton(label: 'Add from Git', icon: Icons.cloud_download_outlined, onPressed: busy ? null : () async => _added(await showGitDialog(context))),
          ]),
          if (!ref.watch(projectFoldersProvider).remembers) ...[
            const SizedBox(height: 10),
            Text('This browser can’t keep the folder open, so you choose it again after your code changes. Your browser may call this “upload”; the code still stays on this computer.', style: TextStyle(fontSize: 12, height: 1.5, color: c.text3)),
          ],
        ]),
      ),
      const SizedBox(height: 28),
      projects.when(
        loading: () => const SkeletonLines(count: 3, height: 22),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(projectsViewModelProvider)),
        data: (list) => list.isEmpty
            ? Padding(padding: const EdgeInsets.all(12), child: Text('No projects yet. Screens are made in a clean, neutral style until you add one.', style: TextStyle(color: c.text3, height: 1.5)))
            : Column(children: [for (final p in list) _ProjectCard(project: p, used: p.id == used, chatId: chat?.id)]),
      ),
    ]);
  }
}

class _ProjectCard extends ConsumerStatefulWidget {
  const _ProjectCard({required this.project, required this.used, required this.chatId});
  final ReferenceProject project;
  final bool used;
  final String? chatId;
  @override
  ConsumerState<_ProjectCard> createState() => _ProjectCardState();
}

class _ProjectCardState extends ConsumerState<_ProjectCard> {
  bool busy = false;

  Future<void> _refresh() async {
    setState(() => busy = true);
    await refreshProject(context, ref, widget.project.id);
    if (mounted) setState(() => busy = false);
  }

  Future<void> _use() async {
    final chat = widget.chatId;
    if (await useReference(context, ref, chatId: chat, project: widget.project) && mounted) context.go(chat == null ? Routes.newChat : Routes.chat(chat));
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final p = widget.project;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: () => context.go(Routes.analysis(p.id, chatId: widget.chatId)),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: widget.used ? c.accentTint : c.bg1, border: Border.all(color: widget.used ? c.reference.withAlpha(140) : c.line), borderRadius: BorderRadius.circular(8)),
          child: Row(children: [
            Diamond(active: widget.used),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Text('${p.widgetCount} widgets · ${p.stateManagement} · ${p.chatCount} chats', style: mono(context, size: 11), overflow: TextOverflow.ellipsis),
              ]),
            ),
            if (widget.used) Text('IN USE', style: mono(context, size: 11, color: c.reference)) else StudioButton(label: 'Use', dense: true, onPressed: _use),
            const SizedBox(width: 4),
            StudioIconButton(icon: busy ? Icons.hourglass_empty : Icons.refresh, tooltip: 'Refresh: read the project again', size: 32, onPressed: busy ? null : _refresh),
            StudioIconButton(icon: Icons.delete_outline, tooltip: 'Remove project', size: 32, onPressed: () => removeProject(context, ref, p)),
          ]),
        ),
      ),
    );
  }
}
