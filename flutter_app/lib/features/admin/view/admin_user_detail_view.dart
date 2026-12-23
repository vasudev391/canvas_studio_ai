import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../auth/view_model/session_view_model.dart';
import '../view_model/admin_view_model.dart';
import 'admin_widgets.dart';

/// One person: status and role, usage and limits, sign-ins, chats.
class AdminUserDetailView extends ConsumerWidget {
  const AdminUserDetailView({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(adminUserProvider(userId));
    return PageBody(children: [
      Align(
        alignment: Alignment.centerLeft,
        child: StudioButton(label: 'Users', icon: Icons.arrow_back, kind: BtnKind.ghost, dense: true, onPressed: () => context.go(Routes.adminUsers)),
      ),
      const SizedBox(height: 8),
      AsyncBody(value: detail, onRetry: () => ref.invalidate(adminUserProvider(userId)), data: (d) => _Detail(d)),
    ]);
  }
}

class _Detail extends ConsumerWidget {
  const _Detail(this.d);
  final AdminUserDetail d;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final p = d.user.profile;
    final me = ref.watch(sessionViewModelProvider.select((s) => s.user));
    final a = ref.read(adminActionsProvider);
    final active = p.status == AccountStatus.active;

    Future<void> toggle() async {
      if (active &&
          !await confirm(context, title: 'Disable ${p.name}?', body: 'They are signed out everywhere and can’t sign in until you enable the account again.', action: 'Disable', danger: true)) {
        return;
      }
      if (context.mounted) await runAction(context, () => a.setEnabled(p.id, !active));
    }

    Future<void> reset() async {
      if (!await confirm(context, title: 'Reset ${p.name}’s password?', body: 'You get a one-time password to give them. They must change it when they sign in.', action: 'Reset')) return;
      final (temp, err) = await a.resetPassword(p.id);
      if (!context.mounted) return;
      if (err != null) return showStudioSnack(context, err);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('One-time password'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Give this to the person privately. It works once; they choose a new one after signing in.'),
            const SizedBox(height: 12),
            SelectableText(temp!, style: mono(context, size: 16)),
          ]),
          actions: [
            StudioButton(label: 'Copy', icon: Icons.copy, onPressed: () => Clipboard.setData(ClipboardData(text: temp))),
            StudioButton(label: 'Done', kind: BtnKind.primary, onPressed: () => Navigator.pop(context)),
          ],
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 14, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Initials(p.initials, size: 48),
        Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(p.name, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
          Text([p.email, if (p.department.isNotEmpty) p.department].join(' · '), style: mono(context, size: 12, color: c.text3)),
        ]),
        StatusChip(p.status),
        if (me?.isSuperAdmin == true && me?.id != p.id)
          DropdownButton<Role>(
            value: p.role,
            underline: const SizedBox.shrink(),
            items: [for (final r in Role.values) DropdownMenuItem(value: r, child: Text(r.label))],
            onChanged: (r) => r == null ? null : runAction(context, () => a.setRole(p.id, r), done: 'Role changed. It applies at their next sign-in.'),
          )
        else
          Text(p.role.label, style: TextStyle(color: c.text2)),
        StudioButton(label: 'Reset password', dense: true, onPressed: reset),
        if (p.status == AccountStatus.pending) ...[
          StudioButton(label: 'Approve', kind: BtnKind.primary, dense: true, onPressed: () => runAction(context, () => a.approve(p.id))),
          StudioButton(label: 'Reject', dense: true, onPressed: () => runAction(context, () => a.reject(p.id))),
        ] else
          StudioButton(label: active ? 'Disable account' : 'Enable account', kind: active ? BtnKind.danger : BtnKind.outline, dense: true, onPressed: toggle),
      ]),
      const SizedBox(height: 20),
      Wrap(spacing: 12, runSpacing: 12, children: [
        SizedBox(width: 300, child: _UsagePanel(d.user.usage)),
        SizedBox(width: 340, child: _LimitsPanel(d)),
        SizedBox(width: 300, child: _Logins(p.id)),
      ]),
      const SizedBox(height: 20),
      _Chats(p.id),
    ]);
  }
}

class _UsagePanel extends StatelessWidget {
  const _UsagePanel(this.u);
  final UsageSummary u;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    Widget n(String big, String small) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(big, style: mono(context, size: 22)),
          Text(small, style: TextStyle(fontSize: 12, color: c.text3)),
        ]);
    return Panel(
      title: 'Usage',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 28, runSpacing: 10, children: [n('${u.monthUsed} / ${u.monthLimit}', 'this month'), n('${u.dayUsed} / ${u.dayLimit}', 'today')]),
        const SizedBox(height: 12),
        LinearProgressIndicator(value: u.monthRatio, minHeight: 6, color: u.monthRatio >= 0.9 ? c.accent : c.reference, backgroundColor: c.line, borderRadius: BorderRadius.circular(3)),
        if (u.monthRatio >= 0.9) Padding(padding: const EdgeInsets.only(top: 10), child: Text('Close to the monthly limit. Add a top-up if they need more.', style: TextStyle(fontSize: 12, color: c.warning))),
      ]),
    );
  }
}

class _LimitsPanel extends ConsumerStatefulWidget {
  const _LimitsPanel(this.d);
  final AdminUserDetail d;
  @override
  ConsumerState<_LimitsPanel> createState() => _LimitsPanelState();
}

class _LimitsPanelState extends ConsumerState<_LimitsPanel> {
  late final _month = TextEditingController(text: widget.d.limit.monthly?.toString() ?? '');
  late final _day = TextEditingController(text: widget.d.limit.daily?.toString() ?? '');

  @override
  void dispose() {
    _month.dispose();
    _day.dispose();
    super.dispose();
  }

  int? _num(String s) => s.trim().isEmpty ? null : int.tryParse(s.trim());

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final a = ref.read(adminActionsProvider);
    final id = widget.d.user.id;
    Widget field(TextEditingController ctl, String label) => Expanded(
          child: TextField(
            controller: ctl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: label, hintText: 'default', isDense: true),
          ),
        );
    return Panel(
      title: 'Limits',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [field(_month, 'Per month'), const SizedBox(width: 10), field(_day, 'Per day')]),
        const SizedBox(height: 8),
        Text('Empty = the default plan. Top-up this month: +${widget.d.limit.topUp}', style: TextStyle(fontSize: 12, color: c.text3)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          StudioButton(label: 'Save', kind: BtnKind.primary, dense: true, onPressed: () => runAction(context, () => a.setLimit(id, monthly: _num(_month.text), daily: _num(_day.text)), done: 'Limits saved.')),
          StudioButton(label: '+ 20 generations', dense: true, onPressed: () => runAction(context, () => a.topUp(id, 20, reason: 'Top-up from admin panel'))),
          StudioButton(label: 'Reset today', dense: true, onPressed: () => runAction(context, () => a.resetToday(id), done: 'Today’s count starts again.')),
        ]),
      ]),
    );
  }
}

class _Logins extends ConsumerWidget {
  const _Logins(this.id);
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    return Panel(
      title: 'Recent sign-ins',
      child: AsyncBody(
        value: ref.watch(adminUserLoginsProvider(id)),
        data: (list) => list.isEmpty
            ? Text('Never signed in.', style: TextStyle(color: c.text3))
            : Column(children: [
                for (final l in list.take(6))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(child: Text(timeAgo(l.time), style: const TextStyle(fontSize: 13))),
                      Text(l.success ? 'ok · ${l.reason}' : l.reason, style: mono(context, size: 12, color: l.success ? c.success : c.accent)),
                    ]),
                  ),
              ]),
      ),
    );
  }
}

class _Chats extends ConsumerWidget {
  const _Chats(this.id);
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    return Panel(
      title: 'Chats',
      trailing: Text('Opening this is in the audit log', style: mono(context, size: 11, color: c.text3)),
      child: AsyncBody(
        value: ref.watch(adminUserChatsProvider(id)),
        data: (chats) => chats.isEmpty
            ? Text('No chats yet.', style: TextStyle(color: c.text3))
            : Column(children: [
                for (final ch in chats)
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 80, child: Text(timeAgo(ch.updated), style: mono(context, size: 12, color: c.text3))),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(ch.title, style: const TextStyle(fontWeight: FontWeight.w500)),
                          Text(ch.lastLine, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.text2)),
                        ]),
                      ),
                      Text(ch.current == null ? '—' : 'REV ${ch.current!.id}', style: mono(context, size: 12, color: c.text2)),
                    ]),
                  ),
              ]),
      ),
    );
  }
}
