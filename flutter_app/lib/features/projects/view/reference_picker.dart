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
import '../../chat/view_model/chats_view_model.dart';
import '../../collab/view_model/collab_view_models.dart';
import '../../workspace/view_model/workspace_view_model.dart';
import '../view_model/projects_view_model.dart';

/// Makes a chat follow a project, a shared style, or (both null) nothing, and
/// says so. Without a chat, it is the choice for the next new chat.
/// Returns whether it worked.
Future<bool> useReference(BuildContext context, WidgetRef ref, {String? chatId, ReferenceProject? project, DesignStyle? style}) async {
  final messenger = ScaffoldMessenger.of(context);
  final projects = ref.read(projectRepositoryProvider);
  void say(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
  try {
    if (chatId != null) {
      await ref.read(chatsViewModelProvider.notifier).setReference(chatId, projectId: project?.id, styleId: style?.id, styleName: style?.name ?? '');
    } else {
      ref.read(activeProjectIdProvider.notifier).set(project?.id);
      ref.read(activeStyleIdProvider.notifier).set(style?.id);
    }
  } catch (e, st) {
    reportError(e, st);
    say(e is ApiException ? e.message : 'Couldn’t change the reference: $e');
    return false;
  }
  if (project == null) {
    say(style == null ? 'No reference is used now' : 'Now using ${style.name}');
    return true;
  }
  var empty = false;
  try {
    empty = (await projects.designProfile(project.id)).isEmpty;
  } catch (_) {
    // Only the extra warning is lost; the project itself is in use.
  }
  say(empty ? 'Now using ${project.name}, but no colours or widgets were found in it. Screens will look neutral.' : 'Now using ${project.name}');
  return true;
}

/// The project button of every chat box: what the next answers follow.
/// [chatId] null = the New chat page.
class ReferencePicker extends ConsumerStatefulWidget {
  const ReferencePicker({super.key, this.chatId});
  final String? chatId;
  @override
  ConsumerState<ReferencePicker> createState() => _ReferencePickerState();
}

class _ReferencePickerState extends ConsumerState<ReferencePicker> {
  bool saving = false;

  Future<void> _use({ReferenceProject? project, DesignStyle? style}) async {
    setState(() => saving = true);
    await useReference(context, ref, chatId: widget.chatId, project: project, style: style);
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final id = widget.chatId;
    final projects = ref.watch(projectsViewModelProvider).value ?? const <ReferenceProject>[];
    final styles = ref.watch(stylesViewModelProvider).value ?? const <DesignStyle>[];
    final chat = id == null ? null : ref.watch(chatByIdProvider(id));
    final projectId = id == null ? ref.watch(activeProjectProvider)?.id : chat?.projectId;
    final styleId = id == null ? ref.watch(activeStyleProvider)?.id : chat?.styleId;
    final working = id != null && ref.watch(workspaceViewModelProvider(id).select((s) => s.generating));
    final label = styleId != null
        ? (chat?.styleRemoved ?? false ? 'Style removed' : 'Style · ${id == null ? ref.watch(activeStyleProvider)?.name : chat!.styleName}')
        : projectId != null
            ? ref.watch(projectNameProvider(projectId))
            : null;
    final known = projects.any((p) => p.id == projectId);

    return PopupMenuButton<String>(
      tooltip: working ? 'You can change this when the AI has finished' : 'What the screens should look like: a project of yours or a shared style',
      enabled: !working && !saving,
      onSelected: (v) {
        switch (v) {
          case '':
            _use();
          case '+':
            context.go(Routes.projectsFor(id));
          case '*':
            context.go(Routes.styles);
          case '?':
            context.go(Routes.analysis(projectId!, chatId: id));
          default:
            v.startsWith('style:') ? _use(style: styles.firstWhere((s) => s.id == v.substring(6))) : _use(project: projects.firstWhere((p) => p.id == v));
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: '', child: Row(children: [Diamond(active: label == null, reference: false), const SizedBox(width: 10), const Text('No reference')])),
        if (projects.isNotEmpty) const PopupMenuItem(enabled: false, height: 28, child: MonoLabel('My projects')),
        for (final p in projects)
          PopupMenuItem(value: p.id, child: Row(children: [Diamond(active: p.id == projectId), const SizedBox(width: 10), Flexible(child: Text(p.name, overflow: TextOverflow.ellipsis))])),
        if (styles.isNotEmpty) const PopupMenuItem(enabled: false, height: 28, child: MonoLabel('Shared styles')),
        for (final s in styles.take(8))
          PopupMenuItem(
            value: 'style:${s.id}',
            child: Row(children: [
              Diamond(active: s.id == styleId),
              const SizedBox(width: 10),
              Flexible(child: Text(s.name, overflow: TextOverflow.ellipsis)),
              if (s.isOfficial) ...[const SizedBox(width: 8), Text('OFFICIAL', style: mono(context, size: 9, color: c.reference))],
            ]),
          ),
        const PopupMenuDivider(),
        if (known) const PopupMenuItem(value: '?', child: Text('See this project’s design')),
        const PopupMenuItem(value: '+', child: Text('Add project…')),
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
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(label ?? 'No reference', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: label == null || working ? c.text2 : c.reference)),
          ),
          Icon(Icons.expand_more, size: 16, color: c.text3),
        ]),
      ),
    );
  }
}
