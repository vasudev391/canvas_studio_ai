import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../../workspace/view_model/notices_view_model.dart';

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

  /// The AI works in this chat, or ended there while I was elsewhere.
  Widget? _mark(StudioColors c, NoticesState notices, String chatId) {
    if (notices.working.contains(chatId)) {
      return Tooltip(message: 'The AI is working', child: SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: c.accent)));
    }
    final ended = notices.marks[chatId];
    if (ended == null) return null;
    final (icon, color) = switch (ended) {
      ChatOutcome.done => (Icons.check_circle, c.success),
      ChatOutcome.yourTurn => (Icons.reply, c.warning),
      ChatOutcome.failed => (Icons.error, c.accent),
    };
    return Tooltip(message: ended.label, child: Icon(icon, size: 14, color: color));
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final projects = ref.watch(projectsViewModelProvider);
    // Projects opened from here go back to the chat on screen.
    final chatId = Routes.chatIn(widget.location);
    final user = ref.watch(sessionViewModelProvider.select((s) => s.user));
    final notices = ref.watch(noticesProvider);
    final protoCount = ref.watch(prototypesProvider).value?.length;
    final chats = (ref.watch(chatsViewModelProvider).value ?? const <Chat>[])
        .where((ch) => !ch.archived)
        .where((ch) => query.isEmpty || ch.title.toLowerCase().contains(query.toLowerCase()))
        .toList();

    return Container(
      decoration: BoxDecoration(color: c.bg1, border: Border(right: BorderSide(color: c.line))),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            StudioButton(label: 'New chat', icon: Icons.add, kind: BtnKind.danger, expand: true, onPressed: () {
              clearReference(ref);
              _go(Routes.newChat);
            }),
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
                  StudioIconButton(icon: Icons.add, tooltip: 'Add project', size: 26, onPressed: () => _go(Routes.projectsFor(chatId))),
                ]),
                const SizedBox(height: 4),
                ...projects.when(
                  loading: () => [const SkeletonLines(count: 2)],
                  error: (e, _) => [Padding(padding: const EdgeInsets.all(8), child: Text('Couldn’t load projects', style: TextStyle(color: c.text3, fontSize: 12)))],
                  data: (list) => [
                    for (final p in list)
                      NavRow(
                        leading: const Diamond(active: false),
                        label: p.name,
                        tooltip: 'Open its design',
                        marker: widget.location == Routes.analysis(p.id),
                        onTap: () => _go(Routes.analysis(p.id, chatId: chatId)),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                const MonoLabel('Chats'),
                const SizedBox(height: 6),
                if (chats.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                    child: Text(query.isEmpty ? 'No chats yet. Start one with New chat.' : 'No match.', style: TextStyle(color: c.text3, fontSize: 12)),
                  ),
                for (final ch in chats)
                  NavRow(label: ch.title, trailing: _mark(c, notices, ch.id), marker: widget.location.startsWith(Routes.chat(ch.id)), onTap: () => _go(Routes.chat(ch.id))),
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
                        Text(user.department, style: TextStyle(fontSize: 12, color: c.text3), overflow: TextOverflow.ellipsis),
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
