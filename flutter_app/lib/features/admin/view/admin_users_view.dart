import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../view_model/admin_view_model.dart';
import 'add_user_dialog.dart';
import 'admin_widgets.dart';

/// People and access: approve, reject, enable, disable. A table on wide
/// windows, cards on phones.
class AdminUsersView extends ConsumerWidget {
  const AdminUsersView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final filter = ref.watch(usersFilterProvider);
    final users = ref.watch(adminUsersProvider);
    final all = users.value ?? const <AdminUser>[];
    int count(AccountStatus? s) => all.where((u) => s == null || u.profile.status == s).length;

    return PageBody(children: [
      const PageHeading(kicker: 'Users', title: 'People and access', description: 'Approving emails the person a sign-in link. Disabling signs them out everywhere. Every change is in the audit log.'),
      const SizedBox(height: 18),
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        for (final (s, label) in [(null, 'All'), (AccountStatus.pending, 'Pending'), (AccountStatus.active, 'Active'), (AccountStatus.disabled, 'Disabled')])
          ChoiceChip(
            label: Text('$label ${count(s)}'),
            selected: filter.status == s,
            showCheckmark: false,
            onSelected: (_) => ref.read(usersFilterProvider.notifier).status(s),
          ),
        SizedBox(
          width: 260,
          child: TextFormField(
            initialValue: filter.query, // still on from the last visit
            onChanged: ref.read(usersFilterProvider.notifier).query,
            style: const TextStyle(fontSize: 13),
            decoration: const InputDecoration(hintText: 'Search name or email', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
          ),
        ),
        StudioButton(label: 'Add user', icon: Icons.person_add_alt, kind: BtnKind.primary, dense: true, onPressed: () => showAddUser(context)),
      ]),
      const SizedBox(height: 16),
      AsyncBody(
        value: users,
        onRetry: () => ref.invalidate(adminUsersProvider),
        data: (list) {
          final rows = list.where((u) => filter.status == null || u.profile.status == filter.status).toList();
          if (rows.isEmpty) return EmptyNote(filter.status == AccountStatus.pending ? 'Nobody is waiting for approval.' : 'No one matches.');
          return LayoutBuilder(builder: (context, box) {
            final wide = box.maxWidth >= 860;
            return Container(
              decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
              child: Column(children: [
                if (wide) const _HeaderRow(),
                for (final u in rows) wide ? _UserRow(u) : _UserCard(u),
              ]),
            );
          });
        },
      ),
    ]);
  }
}

const _flex = [30, 11, 11, 13, 15, 20];

class _HeaderRow extends StatelessWidget {
  const _HeaderRow();
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    const labels = ['Person', 'Role', 'Status', 'Last active', 'This month', ''];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: Row(children: [for (var i = 0; i < labels.length; i++) Expanded(flex: _flex[i], child: MonoLabel(labels[i]))]),
    );
  }
}

class _Actions extends ConsumerWidget {
  const _Actions(this.u);
  final AdminUser u;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.read(adminActionsProvider);
    final p = u.profile;
    return Wrap(spacing: 6, runSpacing: 6, alignment: WrapAlignment.end, children: [
      if (p.status == AccountStatus.pending) ...[
        StudioButton(label: 'Approve', kind: BtnKind.primary, dense: true, onPressed: () => runAction(context, () => a.approve(p.id), done: '${p.name} approved.')),
        StudioButton(label: 'Reject', dense: true, onPressed: () => runAction(context, () => a.reject(p.id))),
      ],
      if (p.status == AccountStatus.disabled || p.status == AccountStatus.rejected)
        StudioButton(label: 'Enable', dense: true, onPressed: () => runAction(context, () => a.setEnabled(p.id, true))),
      if (p.status != AccountStatus.pending) StudioButton(label: 'Open', dense: true, onPressed: () => context.go(Routes.adminUser(p.id))),
    ]);
  }
}

class _UserRow extends StatelessWidget {
  const _UserRow(this.u);
  final AdminUser u;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final p = u.profile;
    return InkWell(
      onTap: p.status == AccountStatus.pending ? null : () => context.go(Routes.adminUser(p.id)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
        child: Row(children: [
          Expanded(
            flex: _flex[0],
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.name, style: const TextStyle(fontWeight: FontWeight.w500)),
              Text(p.email, style: mono(context, size: 12, color: c.text3), overflow: TextOverflow.ellipsis),
              if (u.reason.isNotEmpty) Text('“${u.reason}”', style: TextStyle(fontSize: 12, color: c.text2)),
            ]),
          ),
          Expanded(flex: _flex[1], child: Text(p.role.label)),
          Expanded(flex: _flex[2], child: Align(alignment: Alignment.centerLeft, child: StatusChip(p.status))),
          Expanded(flex: _flex[3], child: Text(shortDate(u.lastActive), style: mono(context, size: 12, color: c.text2))),
          Expanded(flex: _flex[4], child: Align(alignment: Alignment.centerLeft, child: UsageBar(u.usage))),
          Expanded(flex: _flex[5], child: _Actions(u)),
        ]),
      ),
    );
  }
}

class _UserCard extends StatelessWidget {
  const _UserCard(this.u);
  final AdminUser u;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final p = u.profile;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w500))),
          StatusChip(p.status),
        ]),
        Text(p.email, style: mono(context, size: 12, color: c.text3), overflow: TextOverflow.ellipsis),
        if (u.reason.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('“${u.reason}”', style: TextStyle(fontSize: 12, color: c.text2))),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          UsageBar(u.usage, width: 110),
          const SizedBox(width: 10),
          Expanded(child: _Actions(u)),
        ]),
      ]),
    );
  }
}
