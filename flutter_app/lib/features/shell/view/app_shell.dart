import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../auth/view/change_password_view.dart';
import '../../auth/view/log_out_button.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../../settings/view_model/settings_view_model.dart';
import 'sidebar.dart';

/// Top-level areas, used by the activity rail and the phone tab bar.
enum _Area { chats, projects, prototypes, history, settings, styles, shared }

_Area _areaOf(String path) {
  if (path.startsWith('/projects')) return _Area.projects;
  if (path.startsWith('/prototypes')) return _Area.prototypes;
  if (path.startsWith('/history')) return _Area.history;
  if (path.startsWith('/styles')) return _Area.styles;
  if (path.startsWith('/shared')) return _Area.shared;
  if (path.startsWith('/settings')) return _Area.settings;
  return _Area.chats;
}

/// The signed-in frame around every page. Layout comes from window width:
///  * desktop ≥1100: activity rail + sidebar (chat pages) + page
///  * tablet 700–1100: activity rail + page, sidebar in a drawer
///  * phone <700: top bar + page + bottom tabs, sidebar in a drawer
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final area = _areaOf(location);
    final chatPage = location.startsWith('/chat/') && !location.endsWith('/versions') || location == Routes.newChat;

    return LayoutBuilder(builder: (context, box) {
      final size = layoutSizeOf(box.maxWidth);
      if (size == LayoutSize.phone) {
        return Scaffold(
          backgroundColor: c.bg0,
          drawer: Drawer(backgroundColor: c.bg1, child: Sidebar(location: location)),
          appBar: PreferredSize(preferredSize: const Size.fromHeight(52), child: _TopBar(location: location, compact: true, showMenu: true)),
          body: Column(children: [const PasswordBanner(), Expanded(child: child)]),
          bottomNavigationBar: _BottomTabs(area: area),
        );
      }
      final hasSidebar = size == LayoutSize.desktop && chatPage;
      final showSidebar = hasSidebar && ref.watch(settingsViewModelProvider.select((s) => s.chatListOpen));
      return Scaffold(
        backgroundColor: c.bg0,
        drawer: size == LayoutSize.tablet ? Drawer(backgroundColor: c.bg1, child: Sidebar(location: location)) : null,
        body: Column(children: [
          _TopBar(location: location, compact: false, showMenu: size == LayoutSize.tablet, chatList: hasSidebar ? showSidebar : null),
          Expanded(
            child: Row(children: [
              _ActivityRail(area: area),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.centerLeft,
                child: showSidebar ? SizedBox(width: 264, child: Sidebar(location: location)) : const SizedBox(width: 0, height: double.infinity),
              ),
              Expanded(child: ClipRect(child: Column(children: [const PasswordBanner(), Expanded(child: child)]))),
            ]),
          ),
        ]),
      );
    });
  }
}

class _TopBar extends ConsumerWidget {
  const _TopBar({required this.location, required this.compact, required this.showMenu, this.chatList});
  final String location;
  final bool compact;
  final bool showMenu;
  final bool? chatList; // open or hidden; null = none on this page

  String _crumb(WidgetRef ref) {
    final seg = Uri.parse(location).pathSegments;
    if (seg.isEmpty) return '';
    switch (seg.first) {
      case 'chat':
        final chat = ref.watch(chatByIdProvider(seg[1]));
        if (chat == null) return 'Chat';
        final ref0 = chat.styleId != null ? (chat.styleRemoved ? 'Style removed' : 'Style · ${chat.styleName}') : ref.watch(projectNameProvider(chat.projectId));
        final base = '$ref0 / ${chat.title}';
        return seg.length > 2 && seg[2] == 'versions' ? '$base / Revisions' : base;
      case 'new':
        if (seg.length > 1) return seg[1] == 'srs' ? 'New chat / SRS to UI' : 'New chat / Screenshot to UI';
        return 'New chat';
      case 'projects':
        return seg.length > 1 ? 'Projects / ${ref.watch(projectNameProvider(seg[1]))}' : 'Projects';
      case 'prototypes':
        return 'Prototypes';
      case 'history':
        return 'Chat history';
      case 'styles':
        return 'Shared styles';
      case 'shared':
        return seg.length > 1 ? 'Shared with me / chat' : 'Shared with me';
      case 'settings':
        if (seg.length > 2 && seg[2] == 'help') return 'Settings / AI model / Where to find the values';
        if (seg.length > 2) return seg[2] == 'new' ? 'Settings / AI model / New provider' : 'Settings / AI model / Edit';
        return seg.length > 1 ? 'Settings / AI model' : 'Settings';
    }
    return '';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    return Container(
      height: compact ? null : 40,
      padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 12),
      decoration: BoxDecoration(color: c.bg0, border: Border(bottom: BorderSide(color: c.line))),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: compact ? 52 : 40,
          child: Row(children: [
            if (showMenu)
              Builder(builder: (context) => StudioIconButton(icon: Icons.menu, tooltip: 'Chats and projects', onPressed: () => Scaffold.of(context).openDrawer())),
            if (chatList case final open?)
              StudioIconButton(
                icon: open ? Icons.menu_open : Icons.menu,
                tooltip: open ? 'Hide the chat list' : 'Show the chat list',
                size: 32,
                onPressed: ref.read(settingsViewModelProvider.notifier).toggleChatList,
              ),
            const SizedBox(width: 6),
            const StudioMark(),
            const SizedBox(width: 10),
            if (!compact) const Text('NJGroup AI UI Studio', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(_crumb(ref), textAlign: compact ? TextAlign.start : TextAlign.center, overflow: TextOverflow.ellipsis, style: mono(context, color: c.text2)),
              ),
            ),
            LogOutButton(compact: compact),
          ]),
        ),
      ),
    );
  }
}

class _ActivityRail extends ConsumerWidget {
  const _ActivityRail({required this.area});
  final _Area area;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final user = ref.watch(sessionViewModelProvider.select((s) => s.user));
    Widget item(IconData icon, String label, _Area a, String path) => Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: StudioIconButton(icon: icon, tooltip: label, leftMarker: true, selected: area == a, onPressed: () => context.go(path)),
        );
    return Container(
      width: 52,
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(color: c.bg0, border: Border(right: BorderSide(color: c.line))),
      child: Column(children: [
        item(Icons.chat_bubble_outline, 'Chats', _Area.chats, _lastChatPath(ref)),
        item(Icons.folder_outlined, 'Projects', _Area.projects, Routes.projects),
        item(Icons.smartphone_outlined, 'Prototypes', _Area.prototypes, Routes.prototypes),
        item(Icons.history, 'Chat history', _Area.history, Routes.history),
        item(Icons.palette_outlined, 'Shared styles', _Area.styles, Routes.styles),
        item(Icons.people_outline, 'Shared with me', _Area.shared, Routes.shared),
        if (user != null && user.isAdmin)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: StudioIconButton(icon: Icons.admin_panel_settings_outlined, tooltip: 'Admin panel', leftMarker: true, onPressed: () => context.go(Routes.admin)),
          ),
        const Spacer(),
        item(Icons.settings_outlined, 'Settings', _Area.settings, Routes.settings),
        const SizedBox(height: 4),
        if (user != null)
          Tooltip(
            message: user.name,
            child: InkWell(onTap: () => context.go(Routes.settings), customBorder: const CircleBorder(), child: Initials(user.initials)),
          ),
      ]),
    );
  }
}

/// Chats tab goes to the most recent chat, or a new chat when there is none.
String _lastChatPath(WidgetRef ref) {
  final chats = ref.watch(chatsViewModelProvider).value ?? const [];
  final open = chats.where((c) => !c.archived).toList()..sort((a, b) => b.updated.compareTo(a.updated));
  return open.isEmpty ? Routes.newChat : Routes.chat(open.first.id);
}

class _BottomTabs extends ConsumerWidget {
  const _BottomTabs({required this.area});
  final _Area area;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final tabs = [
      (Icons.chat_bubble_outline, 'Chats', _lastChatPath(ref)),
      (Icons.folder_outlined, 'Projects', Routes.projects),
      (Icons.smartphone_outlined, 'Prototypes', Routes.prototypes),
      (Icons.history, 'History', Routes.history),
      (Icons.settings_outlined, 'Settings', Routes.settings),
    ];
    return NavigationBar(
      // Styles and Shared live in the drawer on phones; light up the nearest tab.
      selectedIndex: switch (area) { _Area.styles => 1, _Area.shared => 0, _ => area.index },
      onDestinationSelected: (i) => context.go(tabs[i].$3),
      destinations: [
        for (final t in tabs) NavigationDestination(icon: Icon(t.$1, color: c.text2), selectedIcon: Icon(t.$1, color: c.accent), label: t.$2),
      ],
    );
  }
}
