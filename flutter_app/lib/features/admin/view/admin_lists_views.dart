import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/html_preview.dart';
import '../view_model/admin_view_model.dart';
import 'admin_widgets.dart';

/// Read-only lists across all users: prompts, projects, designs, audit log.

class _Row extends StatelessWidget {
  const _Row({this.when, required this.who, required this.main, this.side, this.sideColor});
  final DateTime? when;
  final String who;
  final String main;
  final String? side;
  final Color? sideColor;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: Wrap(spacing: 14, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (when != null) SizedBox(width: 90, child: Text(timeAgo(when!), style: mono(context, size: 12, color: c.text3))),
        SizedBox(width: 190, child: Text(who, overflow: TextOverflow.ellipsis)),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Text(main)),
        if (side != null) Text(side!, style: mono(context, size: 12, color: sideColor ?? c.text2)),
      ]),
    );
  }
}

Widget _table(BuildContext context, List<Widget> rows) {
  final c = StudioColors.of(context);
  return Container(
    decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
  );
}

class AdminPromptsView extends ConsumerStatefulWidget {
  const AdminPromptsView({super.key});
  @override
  ConsumerState<AdminPromptsView> createState() => _AdminPromptsViewState();
}

class _AdminPromptsViewState extends ConsumerState<AdminPromptsView> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(adminPromptsProvider(_query));
    return PageBody(children: [
      const PageHeading(kicker: 'Prompts', title: 'What people asked the model', description: 'Viewing prompts is written to the audit log.'),
      const SizedBox(height: 16),
      TextField(
        onSubmitted: (v) => setState(() => _query = v.trim()),
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(hintText: 'Search prompt text, then press Enter', prefixIcon: Icon(Icons.search, size: 16)),
      ),
      const SizedBox(height: 14),
      AsyncBody(
        value: data,
        onRetry: () => ref.invalidate(adminPromptsProvider(_query)),
        data: (rows) => rows.isEmpty
            ? EmptyNote(_query.isEmpty ? 'No prompts yet.' : 'No prompt contains “$_query”.')
            : _table(context, [for (final p in rows) _Row(when: p.time, who: p.userName, main: p.text, side: p.chatTitle)]),
      ),
    ]);
  }
}

class AdminProjectsView extends ConsumerWidget {
  const AdminProjectsView({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => PageBody(children: [
        const PageHeading(kicker: 'Projects', title: 'Reference projects', description: 'Flutter projects people analysed to match their design system.'),
        const SizedBox(height: 16),
        AsyncBody(
          value: ref.watch(adminProjectsProvider),
          onRetry: () => ref.invalidate(adminProjectsProvider),
          data: (rows) => rows.isEmpty
              ? const EmptyNote('No reference projects yet.')
              : _table(context, [
                  for (final p in rows)
                    _Row(
                      who: p.ownerEmail,
                      main: p.project.name,
                      side: '${p.project.widgetCount} widgets · ${p.project.stateManagement} · ${p.project.chatCount} chats',
                    ),
                ]),
        ),
      ]);
}

class AdminDesignsView extends ConsumerWidget {
  const AdminDesignsView({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    return PageBody(children: [
      const PageHeading(kicker: 'Designs', title: 'Generated screens', description: 'The latest revision of each chat. Opening this is in the audit log.'),
      const SizedBox(height: 16),
      AsyncBody(
        value: ref.watch(adminDesignsProvider),
        onRetry: () => ref.invalidate(adminDesignsProvider),
        data: (rows) => rows.isEmpty
            ? const EmptyNote('No screens generated yet.')
            : ShowMore(total: rows.length, builder: (count) => Wrap(spacing: 12, runSpacing: 12, children: [
                for (final d in rows.take(count))
                  SizedBox(
                    width: 260,
                    child: Panel(
                      padding: const EdgeInsets.all(10),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: SizedBox(height: 320, child: IgnorePointer(child: HtmlPreview(html: d.html))),
                        ),
                        const SizedBox(height: 8),
                        Text(d.chatTitle, style: const TextStyle(fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis),
                        Text('${d.userEmail} · REV ${d.label} · ${timeAgo(d.time)}', style: mono(context, size: 11, color: c.text3), overflow: TextOverflow.ellipsis),
                      ]),
                    ),
                  ),
              ])),
      ),
    ]);
  }
}

class AdminAuditView extends ConsumerWidget {
  const AdminAuditView({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    Color colorOf(String action) => action.endsWith('approve') || action.endsWith('enable')
        ? c.success
        : action.endsWith('disable') || action.endsWith('reject')
            ? c.accent
            : action.startsWith('limits')
                ? c.warning
                : c.text2;
    return PageBody(children: [
      const PageHeading(kicker: 'Audit log', title: 'Who changed what', description: 'Approvals, status and role changes, limits, password resets, settings, and admins opening someone’s history.'),
      const SizedBox(height: 16),
      AsyncBody(
        value: ref.watch(adminAuditProvider),
        onRetry: () => ref.invalidate(adminAuditProvider),
        data: (rows) => rows.isEmpty
            ? const EmptyNote('Nothing yet.')
            : _table(context, [
                for (final e in rows)
                  _Row(when: e.time, who: e.actor, main: [e.target, e.detail].where((s) => s.isNotEmpty).join(' · '), side: e.action, sideColor: colorOf(e.action)),
              ]),
      ),
    ]);
  }
}
