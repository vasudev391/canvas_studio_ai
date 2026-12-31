import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../auth/view/change_password_view.dart';
import '../../auth/view/log_out_button.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../settings/view_model/settings_view_model.dart';
import '../view_model/admin_view_model.dart';

/// Frame around the admin pages: header with the Demo badge, and the admin
/// menu (a side list on wide windows, a scrolling tab row on phones).
class AdminShell extends ConsumerWidget {
  const AdminShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  static const items = [
    (Icons.insights_outlined, 'Overview', Routes.admin),
    (Icons.group_outlined, 'Users', Routes.adminUsers),
    (Icons.chat_outlined, 'Prompts', Routes.adminPrompts),
    (Icons.folder_outlined, 'Projects', Routes.adminProjects),
    (Icons.dashboard_outlined, 'Designs', Routes.adminDesigns),
    (Icons.speed_outlined, 'Usage & limits', Routes.adminLimits),
    (Icons.memory_outlined, 'AI models', Routes.aiModels),
    (Icons.receipt_long_outlined, 'Audit log', Routes.adminAudit),
    (Icons.bug_report_outlined, 'Errors', Routes.adminErrors),
    (Icons.tune_outlined, 'Settings', Routes.adminSettings),
  ];

  bool _selected(String path) => path == Routes.admin ? location == Routes.admin : location.startsWith(path);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final user = ref.watch(sessionViewModelProvider.select((s) => s.user));
    final demo = ref.watch(adminIsDemoProvider);
    final pending = ref.watch(pendingCountProvider).value ?? 0;
    final open = ref.watch(settingsViewModelProvider.select((s) => s.adminMenuOpen));

    Widget badge() => pending == 0
        ? const SizedBox.shrink()
        : Container(
            margin: const EdgeInsets.only(left: 8),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(color: c.warning, borderRadius: BorderRadius.circular(10)),
            child: Text('$pending', semanticsLabel: '$pending waiting for approval', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.onAccent)),
          );

    final header = Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(color: c.bg0, border: Border(bottom: BorderSide(color: c.line))),
      child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 6, children: [
        const StudioMark(size: 16),
        const Text('NJ Canvas AI', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        MonoLabel('Admin', color: c.accent),
        if (demo)
          Tooltip(
            message: 'Local mode: the panel only sees accounts and usage saved in this browser. Use server mode for the whole team.',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(border: Border.all(color: c.warning), borderRadius: BorderRadius.circular(4)),
              child: Text('DEMO · this browser only', style: mono(context, size: 10, color: c.warning)),
            ),
          ),
        StudioButton(label: 'Back to studio', icon: Icons.arrow_back, kind: BtnKind.ghost, dense: true, onPressed: () => context.go(Routes.newChat)),
        if (user != null)
          PopupMenuButton<String>(
            tooltip: 'Account',
            onSelected: (_) => context.push(Routes.changePassword),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'pw', child: Text('Change password')),
            ],
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Initials(user.initials, size: 26),
              const SizedBox(width: 8),
              Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(user.name, style: const TextStyle(fontSize: 12)),
                Text(user.role.label, style: TextStyle(fontSize: 12, color: c.text3)),
              ]),
            ]),
          ),
        const LogOutButton(),
      ]),
    );

    return Scaffold(
      backgroundColor: c.bg0,
      body: SafeArea(
        child: LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 900;
          final nav = wide
              ? Container(
                  width: open ? 220 : 57,
                  padding: const EdgeInsets.fromLTRB(10, 10, 10, 16),
                  decoration: BoxDecoration(border: Border(right: BorderSide(color: c.line))),
                  child: ListView(children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: StudioIconButton(
                        icon: open ? Icons.menu_open : Icons.menu,
                        tooltip: open ? 'Make the menu small' : 'Make the menu big',
                        onPressed: ref.read(settingsViewModelProvider.notifier).toggleAdminMenu,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final (icon, label, path) in items)
                      if (open)
                        NavRow(
                          label: label,
                          leading: Icon(icon, size: 16, color: _selected(path) ? c.text : c.text3),
                          trailing: label == 'Users' ? badge() : null,
                          selected: _selected(path),
                          marker: _selected(path),
                          onTap: () => context.go(path),
                        )
                      else
                        Badge(
                          isLabelVisible: label == 'Users' && pending > 0,
                          label: Text('$pending', semanticsLabel: '$pending waiting for approval'),
                          backgroundColor: c.warning,
                          textColor: c.onAccent,
                          child: StudioIconButton(icon: icon, tooltip: label, leftMarker: true, selected: _selected(path), onPressed: () => context.go(path)),
                        ),
                  ]),
                )
              : Container(
                  height: 46,
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                  child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
                    for (final (_, label, path) in items)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                        child: ChoiceChip(
                          label: Row(mainAxisSize: MainAxisSize.min, children: [Text(label), if (label == 'Users') badge()]),
                          selected: _selected(path),
                          showCheckmark: false,
                          onSelected: (_) => context.go(path),
                        ),
                      ),
                  ]),
                );
          return Column(children: [
            header,
            const PasswordBanner(),
            Expanded(
              child: wide ? Row(children: [nav, Expanded(child: ClipRect(child: child))]) : Column(children: [nav, Expanded(child: child)]),
            ),
          ]);
        }),
      ),
    );
  }
}
