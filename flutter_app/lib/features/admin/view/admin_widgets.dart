import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';

/// Small pieces shared by the admin screens.

Color statusColor(StudioColors c, AccountStatus s) => switch (s) {
      AccountStatus.pending => c.warning,
      AccountStatus.active => c.success,
      AccountStatus.disabled => c.text3,
      AccountStatus.rejected => c.accent,
    };

class StatusChip extends StatelessWidget {
  const StatusChip(this.status, {super.key});
  final AccountStatus status;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final color = statusColor(c, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(border: Border.all(color: color), borderRadius: BorderRadius.circular(10)),
      child: Text(status.label.toUpperCase(), style: mono(context, size: 10, color: color).copyWith(letterSpacing: 0.6)),
    );
  }
}

/// "23 / 100" with a thin bar; red near the limit.
class UsageBar extends StatelessWidget {
  const UsageBar(this.usage, {super.key, this.width = 120});
  final UsageSummary usage;
  final double width;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final r = usage.monthRatio;
    return SizedBox(
      width: width,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text('${usage.monthUsed} / ${usage.monthLimit}', style: mono(context, size: 12)),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(value: r, minHeight: 4, backgroundColor: c.line, color: r >= 0.9 ? c.accent : c.reference),
        ),
      ]),
    );
  }
}

class Kpi extends StatelessWidget {
  const Kpi({super.key, required this.label, required this.value, this.sub, this.highlight = false, this.onTap});
  final String label;
  final String value;
  final String? sub;
  final bool highlight;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final color = highlight ? c.warning : null;
    return SizedBox(
      width: 190,
      child: Material(
        color: highlight ? c.warning.withAlpha(16) : c.bg1,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: highlight ? c.warning.withAlpha(110) : c.line)),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MonoLabel(label, color: color),
              const SizedBox(height: 8),
              Text(value, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
              if (sub != null) ...[const SizedBox(height: 4), Text(sub!, style: TextStyle(fontSize: 12, color: color ?? c.text3))],
            ]),
          ),
        ),
      ),
    );
  }
}

/// Shows loading / error / data for an AsyncValue, with retry.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({super.key, required this.value, required this.data, this.onRetry});
  final AsyncValue<T> value;
  final Widget Function(T) data;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => value.when(
        // Keeps showing the last data while it reloads after a change.
        skipLoadingOnRefresh: true,
        skipLoadingOnReload: true,
        data: data,
        error: (error, _) => Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: ErrorPanel(error: error, onRetry: onRetry)),
        loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: SkeletonLines(count: 6)),
      );
}

class EmptyNote extends StatelessWidget {
  const EmptyNote(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(8)),
      child: Text(text, style: TextStyle(color: c.text3)),
    );
  }
}

String shortDate(DateTime? t) => t == null ? '—' : timeAgo(t);

/// Confirm dialog; returns true when confirmed.
Future<bool> confirm(BuildContext context, {required String title, required String body, required String action, bool danger = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 380), child: Text(body)),
      actions: [
        StudioButton(label: 'Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(context, false)),
        StudioButton(label: action, kind: danger ? BtnKind.danger : BtnKind.primary, onPressed: () => Navigator.pop(context, true)),
      ],
    ),
  );
  return ok ?? false;
}

/// A first or reset password, shown once so the admin can pass it on.
Future<void> showOneTimePassword(BuildContext context, String password) => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('One-time password'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Give this to the person privately. It is shown only once. They are asked to choose a new one after signing in.'),
          const SizedBox(height: 12),
          SelectableText(password, style: mono(context, size: 16)),
        ]),
        actions: [
          StudioButton(label: 'Copy', icon: Icons.copy, onPressed: () => Clipboard.setData(ClipboardData(text: password))),
          StudioButton(label: 'Done', kind: BtnKind.primary, onPressed: () => Navigator.pop(context)),
        ],
      ),
    );

/// Runs an admin action and shows its error, if any.
Future<void> runAction(BuildContext context, Future<String?> Function() action, {String? done}) async {
  final err = await action();
  if (!context.mounted) return;
  if (err != null) {
    showStudioSnack(context, err);
  } else if (done != null) {
    showStudioSnack(context, done);
  }
}
