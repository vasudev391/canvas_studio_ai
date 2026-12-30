import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../auth/view_model/session_view_model.dart';
import '../view_model/admin_view_model.dart';
import 'admin_widgets.dart';

/// Usage & limits: the default plan, and who is close to their limit.
class AdminLimitsView extends ConsumerWidget {
  const AdminLimitsView({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final users = ref.watch(adminEveryoneProvider);
    return PageBody(maxWidth: 1000, children: [
      const PageHeading(kicker: 'Usage & limits', title: 'How much each person can generate'),
      const SizedBox(height: 18),
      AsyncBody(value: ref.watch(adminSettingsProvider), onRetry: () => ref.invalidate(adminSettingsProvider), data: (s) => _PlanForm(s)),
      const SizedBox(height: 18),
      Panel(
        title: 'Closest to their limit this month',
        child: AsyncBody(
          value: users,
          data: (list) {
            final active = list.where((u) => u.profile.status == AccountStatus.active).toList()..sort((a, b) => b.usage.monthRatio.compareTo(a.usage.monthRatio));
            if (active.isEmpty) return Text('No active people yet.', style: TextStyle(color: c.text3));
            return Column(children: [
              for (final u in active.take(8))
                InkWell(
                  onTap: () => context.go(Routes.adminUser(u.id)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(children: [
                      Expanded(child: Text(u.profile.name)),
                      UsageBar(u.usage, width: 160),
                      const SizedBox(width: 8),
                      Icon(Icons.chevron_right, size: 18, color: c.text3),
                    ]),
                  ),
                ),
            ]);
          },
        ),
      ),
      const SizedBox(height: 18),
      Panel(
        dashed: true,
        child: Text(
          'At the limit the model isn’t called; people see “You’ve used 100 of 100 generations this month. Ask an admin for more.” '
          'Give someone more from their page: their own limits, a top-up for this month, or reset today’s count.',
          style: TextStyle(color: c.text2, height: 1.5),
        ),
      ),
    ]);
  }
}

class _PlanForm extends ConsumerStatefulWidget {
  const _PlanForm(this.s);
  final AppSettingsData s;
  @override
  ConsumerState<_PlanForm> createState() => _PlanFormState();
}

class _PlanFormState extends ConsumerState<_PlanForm> {
  late final _m = TextEditingController(text: '${widget.s.monthly}');
  late final _d = TextEditingController(text: '${widget.s.daily}');
  late final _u = TextEditingController(text: '${widget.s.maxUploadMb}');

  @override
  void dispose() {
    _m.dispose();
    _d.dispose();
    _u.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final m = int.tryParse(_m.text), d = int.tryParse(_d.text), u = int.tryParse(_u.text);
    if (m == null || d == null || u == null || u < 1) return showStudioSnack(context, 'Enter whole numbers (upload at least 1 MB).');
    await runAction(context, () => ref.read(adminActionsProvider).saveSettings(widget.s.copyWith(monthly: m, daily: d, maxUploadMb: u)), done: 'Default plan saved.');
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    Widget field(TextEditingController ctl, String label) => SizedBox(
          width: 170,
          child: TextField(controller: ctl, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: InputDecoration(labelText: label)),
        );
    return Panel(
      title: 'Default plan',
      trailing: Text('for everyone without their own limits', style: mono(context, size: 11, color: c.text3)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
          field(_m, 'Generations / month'),
          field(_d, 'Generations / day'),
          field(_u, 'Max upload (MB)'),
          StudioButton(label: 'Save plan', kind: BtnKind.primary, onPressed: _save),
        ]),
        const SizedBox(height: 10),
        Text('One generation = one request to the model (a new screen, a change, or reading an SRS). Months reset on the 1st, days at midnight IST.',
            style: TextStyle(fontSize: 12, color: c.text3, height: 1.5)),
      ]),
    );
  }
}

/// Sign-up and data retention. Only a super admin can change these.
class AdminSettingsView extends ConsumerWidget {
  const AdminSettingsView({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final superAdmin = ref.watch(sessionViewModelProvider.select((s) => s.user?.isSuperAdmin ?? false));
    return PageBody(maxWidth: 760, children: [
      const PageHeading(kicker: 'Settings', title: 'Sign-up and data'),
      const SizedBox(height: 18),
      if (!superAdmin)
        const EmptyNote('Only a super admin can change these settings.')
      else
        AsyncBody(value: ref.watch(adminSettingsProvider), onRetry: () => ref.invalidate(adminSettingsProvider), data: (s) => _SettingsForm(s)),
    ]);
  }
}

class _SettingsForm extends ConsumerStatefulWidget {
  const _SettingsForm(this.s);
  final AppSettingsData s;
  @override
  ConsumerState<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends ConsumerState<_SettingsForm> {
  late bool _open = widget.s.signupOpen;
  late bool _outside = widget.s.outsideModels;
  late final _domains = TextEditingController(text: widget.s.allowedDomains.join(', '));
  late final _days = TextEditingController(text: '${widget.s.retentionDays}');

  @override
  void dispose() {
    _domains.dispose();
    _days.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final days = int.tryParse(_days.text);
    if (days == null || days < 7) return showStudioSnack(context, 'Keep data at least 7 days.');
    final domains = [for (final d in _domains.text.split(RegExp(r'[,\s]+'))) if (d.trim().isNotEmpty) d.trim().toLowerCase().replaceFirst('@', '')];
    await runAction(context, () => ref.read(adminActionsProvider).saveSettings(widget.s.copyWith(signupOpen: _open, allowedDomains: domains, retentionDays: days, outsideModels: _outside)), done: 'Settings saved.');
    if (mounted && _outside != widget.s.outsideModels) ref.invalidate(aiModelsViewModelProvider); // offered, or not any more
  }

  Future<void> _allowOutside(bool on) async {
    if (on) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Allow AI models outside the company?'),
          content: const SizedBox(
            width: 440,
            child: Text('Prompts, documents and screenshots will leave the company network for whoever uses Gemini, Claude or OpenAI. E-mails, mobile, PAN and Aadhaar numbers in the text are hidden first; names, and anything in a picture, are not.\n\nCheck that your company allows this.'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Allow')),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    setState(() => _outside = on);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final demo = ref.watch(adminIsDemoProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Panel(
        title: 'Sign-up',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _open,
            onChanged: (v) => setState(() => _open = v),
            title: const Text('People can create an account'),
            subtitle: Text('New requests wait for an admin. They get an email when approved.', style: TextStyle(color: c.text3, fontSize: 12)),
          ),
          const SizedBox(height: 8),
          TextField(controller: _domains, decoration: const InputDecoration(labelText: 'Allowed email domains', hintText: 'njgroup.in, njindiainvest.com — empty = any')),
          if (demo) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Emails work in server mode.', style: TextStyle(fontSize: 12, color: c.warning))),
        ]),
      ),
      const SizedBox(height: 14),
      if (!demo) ...[
        Panel(
          title: 'AI models outside the company',
          child: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _outside,
            onChanged: _allowOutside,
            title: const Text('Allow Gemini, Claude and OpenAI'),
            subtitle: Text('Off: only models on the company network. On: people can also add these with an API key, and what they send will leave the company network.', style: TextStyle(color: c.text3, fontSize: 12)),
          ),
        ),
        const SizedBox(height: 14),
      ],
      Panel(
        title: 'Data',
        child: SizedBox(
          width: 220,
          child: TextField(
            controller: _days,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Keep prompts and uploads (days)'),
          ),
        ),
      ),
      const SizedBox(height: 16),
      Align(alignment: Alignment.centerLeft, child: StudioButton(label: 'Save settings', kind: BtnKind.primary, onPressed: _save)),
    ]);
  }
}
