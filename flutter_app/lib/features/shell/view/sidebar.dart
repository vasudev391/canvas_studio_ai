import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../collab/view_model/collab_view_models.dart';
import '../../projects/view_model/projects_view_model.dart';

/// Left sidebar: new chat, search, reference projects, chats, prototypes.
class Sidebar extends ConsumerStatefulWidget {
  const Sidebar({super.key, required this.location});
  final String location;
  @override
  ConsumerState<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends ConsumerState<Sidebar> {
  String query = '';

  /// Navigates and closes the drawer when the sidebar is in one.
  void _go(String path) {
    final scaffold = Scaffold.maybeOf(context);
    if (scaffold != null && scaffold.isDrawerOpen) scaffold.closeDrawer();
    context.go(path);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final projects = ref.watch(projectsViewModelProvider);
    final active = ref.watch(activeProjectProvider);
    final style = ref.watch(activeStyleProvider);
    final user = ref.watch(sessionViewModelProvider.select((s) => s.user));
    final protoCount = ref.watch(prototypesProvider).value?.length;
    final chats = (ref.watch(chatsViewModelProvider).value ?? const <Chat>[])
        .where((ch) => !ch.archived && (style != null ? ch.styleId == style.id : active == null || ch.projectId == active.id))
        .where((ch) => query.isEmpty || ch.title.toLowerCase().contains(query.toLowerCase()))
        .toList();

    return Container(
      decoration: BoxDecoration(color: c.bg1, border: Border(right: BorderSide(color: c.line))),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            StudioButton(label: 'New chat', icon: Icons.add, kind: BtnKind.danger, expand: true, onPressed: () => _go(Routes.newChat)),
            const SizedBox(height: 12),
            TextField(
              onChanged: (v) => setState(() => query = v),
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(hintText: 'Search chats', prefixIcon: Icon(Icons.search, size: 16)),
            ),
            const SizedBox(height: 18),
            Expanded(
              child: ListView(padding: EdgeInsets.zero, children: [
                Row(children: [
                  const Expanded(child: MonoLabel('Reference projects')),
                  StudioIconButton(icon: Icons.add, tooltip: 'Import project', size: 26, onPressed: () => _go(Routes.projects)),
                ]),
                const SizedBox(height: 4),
                NavRow(
                  leading: Diamond(active: active == null, reference: false),
                  label: 'No reference project',
                  selected: active == null && style == null,
                  onTap: () {
                    ref.read(activeProjectIdProvider.notifier).set(null);
                    ref.read(activeStyleIdProvider.notifier).set(null);
                  },
                ),
                if (style != null)
                  NavRow(
                    leading: const Diamond(active: true),
                    label: style.name,
                    tooltip: 'Shared style chosen for new chats · click to see all styles',
                    trailing: Text('STYLE', style: mono(context, size: 10, color: c.reference)),
                    selected: true,
                    onTap: () => _go(Routes.styles),
                  ),
                ...projects.when(
                  loading: () => [const SkeletonLines(count: 2)],
                  error: (e, _) => [Padding(padding: const EdgeInsets.all(8), child: Text('Couldn’t load projects', style: TextStyle(color: c.text3, fontSize: 12)))],
                  data: (list) => [
                    for (final p in list)
                      NavRow(
                        leading: Diamond(active: p.id == active?.id),
                        label: p.name,
                        tooltip: 'Click to make active · right-click or long-press to open its analysis',
                        trailing: p.id == active?.id ? Text('ACTIVE', style: mono(context, size: 10, color: c.reference)) : null,
                        selected: p.id == active?.id,
                        onTap: () => ref.read(activeProjectIdProvider.notifier).set(p.id),
                        onSecondary: () => _go(Routes.analysis(p.id)),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                MonoLabel(style != null ? 'Chats · ${style.name}' : active == null ? 'All chats' : 'Chats · ${active.name}'),
                const SizedBox(height: 6),
                if (chats.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                    child: Text(query.isEmpty ? 'No chats yet. Start one with New chat.' : 'No match.', style: TextStyle(color: c.text3, fontSize: 12)),
                  ),
                for (final ch in chats)
                  NavRow(label: ch.title, marker: widget.location.startsWith(Routes.chat(ch.id)), onTap: () => _go(Routes.chat(ch.id))),
                NavRow(label: 'All chats →', muted: true, onTap: () => _go(Routes.history)),
                const SizedBox(height: 18),
                const MonoLabel('Together'),
                const SizedBox(height: 6),
                NavRow(label: 'Shared styles', marker: widget.location.startsWith(Routes.styles), onTap: () => _go(Routes.styles)),
                NavRow(label: 'Shared with me', marker: widget.location.startsWith(Routes.shared), onTap: () => _go(Routes.shared)),
                const SizedBox(height: 18),
                const MonoLabel('Prototypes'),
                const SizedBox(height: 6),
                NavRow(
                  label: 'Generated screens',
                  trailing: protoCount == null ? null : Text('$protoCount', style: mono(context, size: 11, color: c.text3)),
                  onTap: () => _go(Routes.prototypes),
                ),
              ]),
            ),
            Divider(color: c.line),
            if (user != null)
              InkWell(
                onTap: () => _go(Routes.settings),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(children: [
                    Initials(user.initials, size: 32),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(user.name, style: const TextStyle(fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis),
                        Text(user.department, style: TextStyle(fontSize: 11, color: c.text3), overflow: TextOverflow.ellipsis),
                      ]),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
