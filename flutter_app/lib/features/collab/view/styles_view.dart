import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../view_model/collab_view_models.dart';

enum _Show { all, official, mine }

/// Shared styles: published project looks anyone can build a new chat on.
class StylesView extends ConsumerStatefulWidget {
  const StylesView({super.key});
  @override
  ConsumerState<StylesView> createState() => _StylesViewState();
}

class _StylesViewState extends ConsumerState<StylesView> {
  _Show show = _Show.all;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final styles = ref.watch(stylesViewModelProvider);
    final me = ref.watch(sessionViewModelProvider.select((s) => s.user));

    return PageBody(children: [
      PageHeading(
        kicker: '◆ Shared styles',
        kickerColor: c.reference,
        title: 'Styles',
        description: 'A style is a reference project’s look (colours, type, spacing, widgets) that others can build with. Publish one from a project’s analysis page.',
        actions: [StudioButton(label: 'Publish from a project', icon: Icons.upload_outlined, onPressed: () => context.go(Routes.projects))],
      ),
      const SizedBox(height: 16),
      Segmented<_Show>(
        values: _Show.values,
        selected: show,
        label: (s) => switch (s) { _Show.all => 'All', _Show.official => 'Official', _Show.mine => 'Mine' },
        onChanged: (s) => setState(() => show = s),
      ),
      const SizedBox(height: 16),
      styles.when(
        loading: () => const SkeletonLines(count: 6, height: 20),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(stylesViewModelProvider)),
        data: (all) {
          final list = [
            for (final s in all)
              if (show == _Show.all || (show == _Show.official && s.isOfficial) || (show == _Show.mine && s.ownerId == me?.id)) s,
          ];
          if (list.isEmpty) {
            return Panel(
              dashed: true,
              child: Text(
                switch (show) {
                  _Show.all => 'No styles yet. Open a reference project and choose “Publish as style” to share its look.',
                  _Show.official => 'No official styles yet. Admins can mark a style shared with everyone as official.',
                  _Show.mine => 'You haven’t published a style. Open one of your projects and choose “Publish as style”.',
                },
                style: TextStyle(color: c.text3, height: 1.5),
              ),
            );
          }
          return LayoutBuilder(builder: (context, box) {
            final cols = box.maxWidth >= 1000 ? 3 : (box.maxWidth >= 640 ? 2 : 1);
            final w = (box.maxWidth - (cols - 1) * 16) / cols;
            return Wrap(spacing: 16, runSpacing: 16, children: [
              for (final s in list) SizedBox(width: w, child: _StyleCard(style: s, mine: s.ownerId == me?.id, admin: me?.isAdmin ?? false)),
            ]);
          });
        },
      ),
    ]);
  }
}

class _StyleCard extends ConsumerWidget {
  const _StyleCard({required this.style, required this.mine, required this.admin});
  final DesignStyle style;
  final bool mine;
  final bool admin;

  Future<void> _act(BuildContext context, Future<String?> f, [String? done]) async {
    final err = await f;
    if (!context.mounted) return;
    if (err != null) {
      showStudioSnack(context, err);
    } else if (done != null) {
      showStudioSnack(context, done);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final s = style;
    final p = s.profile;
    final vm = ref.read(stylesViewModelProvider.notifier);
    final active = ref.watch(activeStyleIdProvider) == s.id;
    final reused = p.widgets.where((w) => w.reuse).length;

    return Container(
      decoration: BoxDecoration(
        color: c.bg1,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: active ? c.reference : (s.isOfficial ? c.reference.withAlpha(110) : c.line)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Swatch strip: the style's own colours, nothing decorative.
        SizedBox(
          height: 44,
          child: p.colors.isEmpty
              ? ColoredBox(color: c.bg2, child: Center(child: Text('No colours recorded', style: mono(context, size: 11, color: c.text3))))
              : Row(children: [
                  for (final col in p.colors.take(8))
                    Expanded(child: Tooltip(message: '${col.name} ${col.hex}', child: ColoredBox(color: _hex(col.hex) ?? c.bg2))),
                ]),
        ),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(s.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
              if (s.isOfficial)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(border: Border.all(color: c.reference), borderRadius: BorderRadius.circular(4)),
                  child: Text('OFFICIAL', style: mono(context, size: 10, color: c.reference)),
                ),
            ]),
            const SizedBox(height: 4),
            Text(
              '${mine ? 'You' : s.ownerName} · v${s.version} · ${s.visibility == StyleVisibility.everyone ? 'everyone' : 'only you'} · used in ${s.useCount} chat${s.useCount == 1 ? '' : 's'}',
              style: mono(context, size: 11, color: c.text3),
            ),
            if (s.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(s.description, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, height: 1.5, color: c.text2)),
            ],
            const SizedBox(height: 10),
            Wrap(spacing: 12, runSpacing: 4, children: [
              Text(p.fontFamily.isEmpty ? 'Font —' : p.fontFamily, style: TextStyle(fontSize: 12, color: c.text2)),
              Text('${p.type.length} text styles', style: TextStyle(fontSize: 12, color: c.text2)),
              Text('$reused widgets', style: TextStyle(fontSize: 12, color: c.text2)),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(
                child: StudioButton(
                  label: active ? 'Chosen for new chats' : 'Use in a new chat',
                  icon: active ? Icons.check : null,
                  kind: active ? BtnKind.outline : BtnKind.primary,
                  dense: true,
                  expand: true,
                  onPressed: () {
                    ref.read(activeStyleIdProvider.notifier).set(s.id);
                    context.go(Routes.newChat);
                  },
                ),
              ),
              if (mine || admin)
                PopupMenuButton<String>(
                  tooltip: 'More',
                  icon: Icon(Icons.more_vert, size: 18, color: c.text2),
                  onSelected: (v) async {
                    switch (v) {
                      case 'edit':
                        final r = await _editStyle(context, s);
                        if (r != null && context.mounted) await _act(context, vm.edit(s.id, name: r.$1, description: r.$2));
                      case 'everyone':
                        await _act(context, vm.setVisibility(s.id, StyleVisibility.everyone), 'Everyone can use “${s.name}” now');
                      case 'private':
                        await _act(context, vm.setVisibility(s.id, StyleVisibility.private), '“${s.name}” is only yours now');
                      case 'official':
                        await _act(context, vm.setOfficial(s.id, !s.isOfficial));
                      case 'delete':
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('Delete this style?'),
                            content: Text('Chats built on “${s.name}” keep their screens, but new requests will use no reference.'),
                            actions: [
                              StudioButton(label: 'Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(context, false)),
                              StudioButton(label: 'Delete', kind: BtnKind.danger, onPressed: () => Navigator.pop(context, true)),
                            ],
                          ),
                        );
                        if (ok == true && context.mounted) await _act(context, vm.delete(s.id), 'Style deleted');
                    }
                  },
                  itemBuilder: (_) => [
                    if (mine) const PopupMenuItem(value: 'edit', child: Text('Rename or describe…')),
                    if (mine)
                      s.visibility == StyleVisibility.everyone
                          ? const PopupMenuItem(value: 'private', child: Text('Make it only mine'))
                          : const PopupMenuItem(value: 'everyone', child: Text('Share with everyone')),
                    if (admin && s.visibility == StyleVisibility.everyone)
                      PopupMenuItem(value: 'official', child: Text(s.isOfficial ? 'Remove official mark' : 'Mark as official')),
                    const PopupMenuDivider(),
                    const PopupMenuItem(value: 'delete', child: Text('Delete style')),
                  ],
                ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

Color? _hex(String hex) {
  final h = hex.replaceAll('#', '');
  final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16);
  return v == null ? null : Color(v);
}

Future<(String, String)?> _editStyle(BuildContext context, DesignStyle s) async {
  final name = TextEditingController(text: s.name);
  final desc = TextEditingController(text: s.description);
  final r = await showDialog<(String, String)>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Edit style'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: 12),
          TextField(controller: desc, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'What it’s for')),
        ]),
      ),
      actions: [
        StudioButton(label: 'Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(context)),
        StudioButton(label: 'Save', kind: BtnKind.primary, onPressed: () => Navigator.pop(context, (name.text, desc.text))),
      ],
    ),
  );
  name.dispose();
  desc.dispose();
  return r;
}

/// From a project's analysis page: publish its profile as a style.
Future<void> showPublishStyleDialog(BuildContext context, WidgetRef ref, ReferenceProject project) async {
  final name = TextEditingController(text: project.name);
  final desc = TextEditingController();
  var visibility = StyleVisibility.everyone;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Publish as a style'),
        content: SizedBox(
          width: 440,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Saves a copy of this project’s colours, type, spacing and widget choices. Your code is not shared. Publish again later for a new version.'),
            const SizedBox(height: 14),
            TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Style name')),
            const SizedBox(height: 12),
            TextField(controller: desc, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'What it’s for (optional)', hintText: 'e.g. Partner portal screens')),
            const SizedBox(height: 12),
            RadioGroup<StyleVisibility>(
              groupValue: visibility,
              onChanged: (v) => setState(() => visibility = v ?? visibility),
              child: const Column(children: [
                RadioListTile(value: StyleVisibility.everyone, contentPadding: EdgeInsets.zero, title: Text('Everyone in NJ can use it')),
                RadioListTile(value: StyleVisibility.private, contentPadding: EdgeInsets.zero, title: Text('Only me, for now')),
              ]),
            ),
          ]),
        ),
        actions: [
          StudioButton(label: 'Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(context, false)),
          StudioButton(label: 'Publish', kind: BtnKind.primary, onPressed: () => Navigator.pop(context, true)),
        ],
      ),
    ),
  );
  if (ok == true) {
    final err = await ref.read(stylesViewModelProvider.notifier).publish(projectId: project.id, name: name.text, description: desc.text, visibility: visibility);
    if (context.mounted) {
      if (err != null) {
        showStudioSnack(context, err);
      } else {
        showStudioSnack(context, 'Published “${name.text.trim()}”');
        context.go(Routes.styles);
      }
    }
  }
  name.dispose();
  desc.dispose();
}
