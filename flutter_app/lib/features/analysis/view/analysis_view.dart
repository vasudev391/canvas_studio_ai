import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../collab/view/styles_view.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view/projects_view.dart';
import '../../projects/view/reference_picker.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../view_model/analysis_view_model.dart';

/// The "blueprint" of a reference project: colours, type, spacing, widgets
/// and architecture. What the user corrects here is what the AI follows.
class AnalysisView extends ConsumerStatefulWidget {
  const AnalysisView({super.key, required this.projectId, this.chatId});
  final String projectId;
  final String? chatId; // the chat this was opened from
  @override
  ConsumerState<AnalysisView> createState() => _AnalysisViewState();
}

class _AnalysisViewState extends ConsumerState<AnalysisView> {
  String filter = '';
  bool refreshing = false;

  Future<void> _refresh() async {
    setState(() => refreshing = true);
    await refreshProject(context, ref, widget.projectId);
    if (mounted) setState(() => refreshing = false);
  }

  Future<void> _remove(ReferenceProject project, String? chatId) async {
    if (await removeProject(context, ref, project) && mounted) context.go(Routes.projectsFor(chatId));
  }

  Future<void> _use(ReferenceProject project, String? chatId) async {
    if (await useReference(context, ref, chatId: chatId, project: project) && mounted) context.go(chatId == null ? Routes.newChat : Routes.chat(chatId));
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final profile = ref.watch(analysisViewModelProvider(widget.projectId));
    final project = (ref.watch(projectsViewModelProvider).value ?? const <ReferenceProject>[]).where((p) => p.id == widget.projectId).firstOrNull;
    final chat = widget.chatId == null ? null : ref.watch(chatByIdProvider(widget.chatId!));

    return PageBody(children: [
      PageHeading(
        kicker: chat == null ? '◆ Project design' : '◆ Project design · for your chat “${chat.title}”',
        kickerColor: c.reference,
        title: project?.name ?? '…',
        description: project == null ? null : '${profile.value?.scannedFiles ?? '…'} files read · ${project.stateManagement}',
        actions: [
          StudioButton(label: 'Refresh', icon: Icons.refresh, busy: refreshing, tooltip: 'Read the project again after its code changed', onPressed: project == null || refreshing ? null : _refresh),
          StudioButton(label: 'Remove', icon: Icons.delete_outline, onPressed: project == null ? null : () => _remove(project, chat?.id)),
          StudioButton(
            label: 'Publish as style',
            icon: Icons.upload_outlined,
            tooltip: 'Let colleagues build screens with this look',
            onPressed: project == null || profile.value == null ? null : () => showPublishStyleDialog(context, ref, project),
          ),
          StudioButton(
            label: 'Use as reference',
            kind: BtnKind.primary,
            tooltip: chat == null ? 'Start a new chat that follows this project' : 'Go back to your chat and follow this project',
            onPressed: project == null ? null : () => _use(project, chat?.id),
          ),
        ],
      ),
      const SizedBox(height: 18),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: c.accentTint, border: Border.all(color: c.accent.withAlpha(90)), borderRadius: BorderRadius.circular(6)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('◇', style: TextStyle(color: c.accent)),
          const SizedBox(width: 10),
          Expanded(child: Text('Review what was found. Anything you correct here is what the AI follows. Mark a widget as “Don’t reuse” to keep it out of new screens.', style: TextStyle(fontSize: 12, height: 1.5, color: c.text))),
        ]),
      ),
      const SizedBox(height: 20),
      profile.when(
        loading: () => const SkeletonLines(count: 8, height: 20),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(analysisViewModelProvider(widget.projectId))),
        data: (p) => p.isEmpty ? _Notice(p.scannedFiles == 0 ? 'Nothing was saved from this project. Press Refresh.' : 'No colours, text sizes or widgets were found in this project, so screens will look neutral.') : LayoutBuilder(builder: (context, box) {
          final left = Column(children: [if (p.kit.isNotEmpty) ...[_Kit(p), const SizedBox(height: 20)], _Colours(p), const SizedBox(height: 20), _Type(p), const SizedBox(height: 20), _Spacing(p)]);
          final right = Column(children: [
            _Widgets(profile: p, filter: filter, onFilter: (v) => setState(() => filter = v), onToggle: ref.read(analysisViewModelProvider(widget.projectId).notifier).toggleReuse),
            const SizedBox(height: 20),
            _Architecture(p),
          ]);
          if (box.maxWidth < 900) return Column(children: [left, const SizedBox(height: 20), right]);
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: left), const SizedBox(width: 20), Expanded(child: right)]);
        }),
      ),
    ]);
  }
}

/// Longer lists scroll in their own box, so a big project keeps a short page.
const _listHeight = 440.0;

class _Notice extends StatelessWidget {
  const _Notice(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: c.warning.withAlpha(22), border: Border.all(color: c.warning.withAlpha(110)), borderRadius: BorderRadius.circular(6)),
      child: Row(children: [Icon(Icons.info_outline, size: 18, color: c.warning), const SizedBox(width: 10), Expanded(child: Text(text, style: const TextStyle(height: 1.5)))]),
    );
  }
}

/// What the team's design kit holds, and which parts lack an example.
class _Kit extends StatelessWidget {
  const _Kit(this.p);
  final DesignProfile p;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final items = [for (final i in p.kit['items'] as List? ?? const []) i as Map];
    String count(String kind, String name) {
      final n = items.where((i) => i['kind'] == kind).length;
      return '$n $name${n == 1 ? '' : 's'}';
    }

    final without = [for (final i in items) if ('${i['html'] ?? ''}'.isEmpty) '${i['name']}'];
    final rules = '${p.kit['rules'] ?? ''}'.isNotEmpty;
    final style = TextStyle(fontSize: 12, height: 1.5, color: c.text2);
    return Panel(
      title: 'Design kit',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text([count('widget', 'widget'), count('pattern', 'pattern'), count('screen', 'screen type'), rules ? 'rules' : 'no rules yet'].join(' · '), style: TextStyle(height: 1.5, color: c.text)),
        const SizedBox(height: 6),
        Text('Each new screen gets the rules, the exact values and the examples it needs. After a build, the screen is compared with these values.', style: style),
        if (without.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('${without.length} with no HTML example, so the AI only knows the name: ${without.take(12).join(', ')}${without.length > 12 ? ' …' : ''}', style: style.copyWith(color: c.warning)),
        ],
      ]),
    );
  }
}

class _Colours extends StatelessWidget {
  const _Colours(this.p);
  final DesignProfile p;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Panel(
      title: 'Colours',
      trailing: Text('${p.colors.length} found', style: mono(context, size: 11, color: c.text3)),
      child: p.colors.isEmpty
          ? Text('No named colours found. Include the file with your Color(0xFF…) constants.', style: TextStyle(fontSize: 12, color: c.text3))
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ConstrainedBox(constraints: const BoxConstraints(maxHeight: _listHeight), child: ScrollArea(builder: (controller) => GridView.extent(
          controller: controller,
          shrinkWrap: true,
          padding: const EdgeInsets.only(right: 14),
          maxCrossAxisExtent: 120,
          mainAxisSpacing: 12,
          crossAxisSpacing: 10,
          childAspectRatio: 1.15,
          children: [
            for (final t in p.colors)
              Tooltip(
                message: '${t.name} ${t.hex}',
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Container(decoration: BoxDecoration(color: t.color, borderRadius: BorderRadius.circular(4), border: Border.all(color: c.line)))),
                  const SizedBox(height: 6),
                  Text(t.name, style: mono(context, size: 11, color: c.text), overflow: TextOverflow.ellipsis),
                  Text(t.hex, style: mono(context, size: 11, color: c.text3)),
                ]),
              ),
          ],
        ))),
        if (p.hardCodedColours > 0) ...[
          const SizedBox(height: 12),
          Text('${p.hardCodedColours} hard-coded hex values found outside AppColors', style: TextStyle(fontSize: 12, color: c.warning)),
        ],
      ]),
    );
  }
}

class _Type extends StatelessWidget {
  const _Type(this.p);
  final DesignProfile p;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Panel(
      title: 'Typography',
      trailing: Text(p.fontFamily.isEmpty ? 'default font' : p.fontFamily, style: mono(context, size: 11, color: c.text3)),
      child: p.type.isEmpty
          ? Text('No font sizes found.', style: TextStyle(fontSize: 12, color: c.text3))
          : Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFFF4F6FA), borderRadius: BorderRadius.circular(6)),
        child: Column(children: [
          for (final t in p.type)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Expanded(
                  child: Text(t.sample,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'Poppins', fontSize: t.size, fontWeight: FontWeight.values[(t.weight ~/ 100 - 1).clamp(0, 8)], color: const Color(0xFF172033))),
                ),
                const SizedBox(width: 10),
                Text('${t.name} · ${t.size.round()}/${t.lineHeight.round()} · ${t.weight}', style: mono(context, size: 11, color: const Color(0xFF5B6478))),
              ]),
            ),
        ]),
      ),
    );
  }
}

class _Spacing extends StatelessWidget {
  const _Spacing(this.p);
  final DesignProfile p;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Panel(
      title: 'Spacing & radius',
      child: p.spacing.isEmpty && p.radii.isEmpty
          ? Text('No spacing or radius values found.', style: TextStyle(fontSize: 12, color: c.text3))
          : Wrap(spacing: 16, runSpacing: 16, crossAxisAlignment: WrapCrossAlignment.end, children: [
        for (final s in p.spacing)
          Column(mainAxisSize: MainAxisSize.min, children: [
            Container(width: s.toDouble(), height: s.toDouble(), color: c.reference),
            const SizedBox(height: 6),
            Text('$s', style: mono(context, size: 11, color: c.text3)),
          ]),
        const SizedBox(width: 12),
        for (final r in p.radii)
          Column(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 40, height: 32, decoration: BoxDecoration(border: Border.all(color: c.text2, width: 1.5), borderRadius: BorderRadius.circular(r.toDouble()))),
            const SizedBox(height: 6),
            Text('r $r', style: mono(context, size: 11, color: c.text3)),
          ]),
      ]),
    );
  }
}

class _Widgets extends StatelessWidget {
  const _Widgets({required this.profile, required this.filter, required this.onFilter, required this.onToggle});
  final DesignProfile profile;
  final String filter;
  final ValueChanged<String> onFilter;
  final ValueChanged<CommonWidget> onToggle;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final list = profile.widgets.where((w) => filter.isEmpty || w.name.toLowerCase().contains(filter.toLowerCase()) || w.kind.toLowerCase().contains(filter.toLowerCase())).toList();
    return Panel(
      title: 'Common widgets  ${profile.widgets.length}',
      trailing: SizedBox(
        width: 150,
        child: TextField(onChanged: onFilter, style: const TextStyle(fontSize: 12), decoration: const InputDecoration(hintText: 'Filter', prefixIcon: Icon(Icons.search, size: 14))),
      ),
      child: Container(
        decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
        clipBehavior: Clip.antiAlias,
        constraints: const BoxConstraints(maxHeight: _listHeight),
        child: list.isEmpty
            ? Padding(padding: const EdgeInsets.all(14), child: Text('No widget matches “$filter”.', style: TextStyle(color: c.text3)))
            : ScrollArea(builder: (controller) => ListView.builder(
          key: const Key('widget list'),
          controller: controller,
          shrinkWrap: true,
          itemCount: list.length,
          itemBuilder: (_, i) => Container(
              padding: const EdgeInsets.fromLTRB(12, 6, 18, 6),
              decoration: BoxDecoration(border: i < list.length - 1 ? Border(bottom: BorderSide(color: c.line.withAlpha(120))) : null),
              child: Row(children: [
                Expanded(flex: 3, child: Text(list[i].name, overflow: TextOverflow.ellipsis, style: mono(context, color: list[i].reuse ? c.reference : c.text3))),
                Expanded(flex: 2, child: Text(list[i].kind, style: TextStyle(fontSize: 12, color: c.text2))),
                SizedBox(width: 48, child: Text('${list[i].uses}×', style: mono(context, size: 11))),
                Tooltip(
                  message: list[i].reuse ? 'AI prefers this widget' : 'AI will not use this widget',
                  child: Switch(value: list[i].reuse, onChanged: (_) => onToggle(list[i])),
                ),
              ]),
            ),
        )),
      ),
    );
  }
}

class _Architecture extends StatelessWidget {
  const _Architecture(this.p);
  final DesignProfile p;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Panel(
      title: 'Architecture',
      child: Wrap(spacing: 24, runSpacing: 16, children: [
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          MonoLabel(p.modules.isEmpty ? 'Files' : 'Modules'),
          const SizedBox(height: 2),
          Text(p.modules.isEmpty && p.folders.isEmpty ? '${p.scannedFiles} files' : p.folders, style: mono(context, size: 12).copyWith(height: 1.7)),
          if (p.missingModules.isNotEmpty) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Text('Not in this folder, so not read: ${p.missingModules.join(', ')}', style: TextStyle(fontSize: 12, height: 1.5, color: c.warning)),
            ),
          ],
        ]),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 280),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final e in p.conventions.entries) ...[
              MonoLabel(e.key),
              const SizedBox(height: 2),
              Text(e.value, style: TextStyle(fontSize: 12, color: c.text)),
              const SizedBox(height: 10),
            ],
          ]),
        ),
      ]),
    );
  }
}
