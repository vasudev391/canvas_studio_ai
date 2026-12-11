import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../view_model/admin_view_model.dart';
import 'admin_widgets.dart';

class AdminOverviewView extends ConsumerWidget {
  const AdminOverviewView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final days = ref.watch(overviewDaysProvider);
    final data = ref.watch(adminOverviewProvider);
    return PageBody(children: [
      PageHeading(
        kicker: 'Overview',
        title: 'How the studio is being used',
        actions: [
          Segmented<int>(values: const [7, 30, 90], selected: days, label: (d) => '$d days', onChanged: ref.read(overviewDaysProvider.notifier).set),
        ],
      ),
      const SizedBox(height: 20),
      AsyncBody(value: data, onRetry: () => ref.invalidate(adminOverviewProvider), data: (o) => _Body(o, days: days)),
    ]);
  }
}

class _Body extends StatelessWidget {
  const _Body(this.o, {required this.days});
  final AdminOverview o;
  final int days;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    String pct(double? v) => v == null ? '—' : '${(v * 100).round()}%';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 12, runSpacing: 12, children: [
        Kpi(label: 'Active today', value: '${o.activeToday}', sub: 'of ${o.usersTotal} people'),
        Kpi(label: 'Generations today', value: '${o.gensToday}', sub: '${o.gensMonth} this month'),
        Kpi(label: 'Success rate', value: pct(o.successRate), sub: 'last $days days'),
        Kpi(label: 'Avg. generation', value: o.avgSeconds == null ? '—' : '${o.avgSeconds!.round()} s'),
        Kpi(
          label: 'Waiting for approval',
          value: '${o.pending}',
          sub: o.pending == 0 ? 'nobody waiting' : 'Review now →',
          highlight: o.pending > 0,
          onTap: () => context.go(Routes.adminUsers),
        ),
      ]),
      const SizedBox(height: 16),
      Wrap(spacing: 12, runSpacing: 12, children: [
        _Box(
          title: 'Generations per day',
          trailing: Text('last $days days · IST', style: mono(context, size: 11, color: c.text3)),
          width: 640,
          child: _DayChart(o.daily),
        ),
        _Box(
          title: 'Top users this month',
          width: 320,
          child: o.topUsers.isEmpty
              ? Text('No generations yet this month.', style: TextStyle(color: c.text3))
              : Column(children: [
                  for (final u in o.topUsers) _Line(left: u.name, right: '${u.count}', bar: u.count / o.topUsers.first.count),
                ]),
        ),
        _Box(
          title: 'Models',
          width: 320,
          child: o.topModels.isEmpty
              ? Text('No model calls in this period.', style: TextStyle(color: c.text3))
              : Column(children: [for (final m in o.topModels) _Line(left: m.name, right: '${m.count} ok · ${m.detail}')]),
        ),
        _Box(
          title: 'Recent failures',
          width: 640,
          child: o.recentFailures.isEmpty
              ? Text('No failures.', style: TextStyle(color: c.text3))
              : Column(children: [for (final f in o.recentFailures) _Line(left: f.name, right: f.detail, rightColor: c.accent)]),
        ),
      ]),
    ]);
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.title, required this.child, this.trailing, required this.width});
  final String title;
  final Widget child;
  final Widget? trailing;
  final double width;
  @override
  Widget build(BuildContext context) {
    // Full width on narrow windows, a fixed column width otherwise.
    final narrow = MediaQuery.sizeOf(context).width < 900;
    return SizedBox(width: narrow ? double.infinity : width, child: Panel(title: title, trailing: trailing, child: child));
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.left, required this.right, this.bar, this.rightColor});
  final String left;
  final String right;
  final double? bar;
  final Color? rightColor;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: Row(children: [
        Expanded(child: Text(left, overflow: TextOverflow.ellipsis)),
        const SizedBox(width: 12),
        Flexible(child: Text(right, overflow: TextOverflow.ellipsis, style: mono(context, size: 12, color: rightColor ?? c.text2))),
        if (bar != null) ...[
          const SizedBox(width: 10),
          SizedBox(width: 70, child: LinearProgressIndicator(value: bar, minHeight: 6, color: c.accent, backgroundColor: c.line, borderRadius: BorderRadius.circular(3))),
        ],
      ]),
    );
  }
}

/// Bar per day; today in the accent colour.
class _DayChart extends StatelessWidget {
  const _DayChart(this.days);
  final List<DayCount> days;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final max = days.fold<int>(0, (m, d) => d.count > m ? d.count : m);
    final total = days.fold<int>(0, (a, d) => a + d.count);
    String label(DateTime d) => '${d.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][d.month - 1]}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
        label: 'Bar chart: $total generations over ${days.length} days, most in one day $max',
        child: SizedBox(
          height: 170,
          child: CustomPaint(painter: _BarsPainter([for (final d in days) d.count], max, c.lineStrong, c.accent, c.line)),
        ),
      ),
      const SizedBox(height: 6),
      if (days.isNotEmpty)
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(label(days.first.date), style: mono(context, size: 11, color: c.text3)),
          Text('Today', style: mono(context, size: 11, color: c.text3)),
        ]),
    ]);
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.values, this.max, this.bar, this.today, this.axis);
  final List<int> values;
  final int max;
  final Color bar;
  final Color today;
  final Color axis;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Rect.fromLTWH(0, size.height - 1, size.width, 1), Paint()..color = axis);
    if (values.isEmpty) return;
    final gap = values.length > 60 ? 1.0 : 3.0;
    final w = (size.width - gap * (values.length - 1)) / values.length;
    for (var i = 0; i < values.length; i++) {
      final h = max == 0 ? 0.0 : (values[i] / max) * (size.height - 4);
      final r = RRect.fromRectAndCorners(Rect.fromLTWH(i * (w + gap), size.height - 1 - h, w, h), topLeft: const Radius.circular(2), topRight: const Radius.circular(2));
      canvas.drawRRect(r, Paint()..color = i == values.length - 1 ? today : bar);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.values != values || old.max != max;
}
