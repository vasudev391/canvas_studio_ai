import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../data/models/models.dart';
import '../../../core/theme/studio_colors.dart';

/// Colours of the *reference project* (placeholder values from the analysis).
/// The generated screen is drawn in these, not in the studio's colours.
class RefColors {
  static const primary = Color(0xFF1F4FB8);
  static const primaryDark = Color(0xFF12306B);
  static const secondary = Color(0xFF3FA7A0);
  static const background = Color(0xFFF4F6FA);
  static const surface = Color(0xFFFFFFFF);
  static const border = Color(0xFFE3E7EF);
  static const text = Color(0xFF172033);
  static const text2 = Color(0xFF5B6478);
  static const success = Color(0xFF1E8A4C);
  static const error = Color(0xFFC23B32);
  static const warning = Color(0xFFE0A030);
  static const muted = Color(0xFFB9C2D3);
}

/// Stand-in for a generated screen. In the real app this area shows the
/// HTML (phase 1) or Dart preview (phase 2) returned by the backend.
///
/// Every named block can be tapped to select it for an AI edit.
class GeneratedPortfolioScreen extends StatelessWidget {
  const GeneratedPortfolioScreen({
    super.key,
    required this.layout,
    this.selected,
    this.onSelect,
    this.onOpenFund,
    this.showTags = true,
  });

  static const defaultLayout = SummaryLayout.gradientCard;

  final SummaryLayout layout;
  final String? selected;
  final ValueChanged<String>? onSelect;
  final VoidCallback? onOpenFund;
  final bool showTags;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 640;
      final summary = _Selectable(
        name: 'InvestmentSummaryCard',
        selected: selected,
        onSelect: onSelect,
        showTag: showTags,
        child: _Summary(layout: layout),
      );
      final distribution = _Selectable(
        name: 'DistributionCard',
        selected: selected,
        onSelect: onSelect,
        showTag: showTags,
        child: const _Distribution(),
      );
      final funds = _Selectable(
        name: 'FundList',
        selected: selected,
        onSelect: onSelect,
        showTag: showTags,
        child: _FundList(onOpen: onOpenFund),
      );
      final button = _Selectable(
        name: 'PrimaryButton',
        selected: selected,
        onSelect: onSelect,
        showTag: showTags,
        child: Container(
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: RefColors.primary, borderRadius: BorderRadius.circular(10)),
          child: const Text('Invest more', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
        ),
      );

      return DefaultTextStyle(
        style: const TextStyle(color: RefColors.text, fontSize: 13, fontFamily: 'Poppins', fontFamilyFallback: [kSans]),
        child: ColoredBox(
          color: RefColors.background,
          child: Column(children: [
            _AppBar(wide: wide),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(wide ? 24 : 14),
                child: wide
                    ? Column(children: [
                        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Expanded(flex: 3, child: summary),
                          const SizedBox(width: 16),
                          Expanded(flex: 2, child: distribution),
                        ]),
                        const SizedBox(height: 16),
                        funds,
                        const SizedBox(height: 16),
                        Align(alignment: Alignment.centerRight, child: SizedBox(width: 220, child: button)),
                      ])
                    : Column(children: [
                        summary,
                        const SizedBox(height: 12),
                        distribution,
                        const SizedBox(height: 12),
                        funds,
                        const SizedBox(height: 12),
                        button,
                      ]),
              ),
            ),
            if (!wide) const _BottomNav(),
          ]),
        ),
      );
    });
  }
}

class _Selectable extends StatefulWidget {
  const _Selectable({required this.name, required this.child, this.selected, this.onSelect, this.showTag = true});
  final String name;
  final Widget child;
  final String? selected;
  final ValueChanged<String>? onSelect;
  final bool showTag;
  @override
  State<_Selectable> createState() => _SelectableState();
}

class _SelectableState extends State<_Selectable> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final on = widget.selected == widget.name;
    final interactive = widget.onSelect != null;
    final outline = on ? c.accent : (_hover && interactive ? c.reference : Colors.transparent);
    return MouseRegion(
      cursor: interactive ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        onTap: interactive ? () => widget.onSelect!(widget.name) : null,
        child: Stack(clipBehavior: Clip.none, children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              border: Border.all(color: outline, width: 2),
              borderRadius: BorderRadius.circular(14),
            ),
            child: widget.child,
          ),
          if (widget.showTag && (on || (_hover && interactive)))
            Positioned(
              top: -10,
              left: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: on ? c.accent : c.reference, borderRadius: BorderRadius.circular(3)),
                child: Text(widget.name, style: mono(context, size: 10, color: c.onAccent)),
              ),
            ),
        ]),
      ),
    );
  }
}

class _AppBar extends StatelessWidget {
  const _AppBar({required this.wide});
  final bool wide;
  @override
  Widget build(BuildContext context) => Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: const BoxDecoration(color: RefColors.surface, border: Border(bottom: BorderSide(color: RefColors.border))),
        child: const Row(children: [
          Icon(Icons.arrow_back, size: 18, color: RefColors.text),
          SizedBox(width: 10),
          Text('Portfolio', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          Spacer(),
          Text('As of 10 Dec', style: TextStyle(fontSize: 12, color: RefColors.text2)),
        ]),
      );
}

class _Summary extends StatelessWidget {
  const _Summary({required this.layout});
  final SummaryLayout layout;
  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SizeTransition(sizeFactor: a, child: child),
      ),
      child: switch (layout) {
        SummaryLayout.rows => const _SummaryRows(key: ValueKey('rows')),
        SummaryLayout.gradientCard => const _SummaryGradient(key: ValueKey('grad')),
        SummaryLayout.splitCard => const _SummarySplit(key: ValueKey('split')),
      },
    );
  }
}

class _SummaryRows extends StatelessWidget {
  const _SummaryRows({super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: RefColors.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: RefColors.border)),
        child: const Column(children: [
          _KV('Total investment', '₹ 8,40,000'),
          SizedBox(height: 8),
          _KV('Current value', '₹ 9,62,310'),
          SizedBox(height: 8),
          _KV('Profit / loss', '+ ₹ 1,22,310', color: RefColors.success),
        ]),
      );
}

class _KV extends StatelessWidget {
  const _KV(this.k, this.v, {this.color});
  final String k;
  final String v;
  final Color? color;
  @override
  Widget build(BuildContext context) => Row(children: [
        Text(k),
        const Spacer(),
        Text(v, style: TextStyle(fontWeight: FontWeight.w600, color: color)),
      ]);
}

class _SummaryGradient extends StatelessWidget {
  const _SummaryGradient({super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: const LinearGradient(colors: [RefColors.primary, RefColors.primaryDark], begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: const DefaultTextStyle(
          style: TextStyle(color: Colors.white, fontSize: 13),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Total investment', style: TextStyle(fontSize: 11, color: Color(0xD9FFFFFF))),
            SizedBox(height: 2),
            Text('₹ 8,40,000', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
            SizedBox(height: 10),
            Row(children: [
              Expanded(child: _Glass('Current value', '₹ 9,62,310')),
              SizedBox(width: 8),
              Expanded(child: _Glass('Profit / loss', '+ ₹ 1,22,310', valueColor: Color(0xFF9BE3B5))),
            ]),
          ]),
        ),
      );
}

class _Glass extends StatelessWidget {
  const _Glass(this.k, this.v, {this.valueColor});
  final String k;
  final String v;
  final Color? valueColor;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: const Color(0x1FFFFFFF), borderRadius: BorderRadius.circular(8)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: const TextStyle(fontSize: 10, color: Color(0xD9FFFFFF))),
          Text(v, style: TextStyle(fontWeight: FontWeight.w600, color: valueColor ?? Colors.white)),
        ]),
      );
}

class _SummarySplit extends StatelessWidget {
  const _SummarySplit({super.key});
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: RefColors.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: RefColors.border)),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              width: 120,
              color: RefColors.primary,
              padding: const EdgeInsets.all(12),
              child: const Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('Invested', style: TextStyle(fontSize: 11, color: Color(0xD9FFFFFF))),
                Text('₹ 8.40 L', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Colors.white)),
              ]),
            ),
            const Expanded(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  _KV('Current', '₹ 9,62,310'),
                  SizedBox(height: 6),
                  _KV('P/L', '+14.6%', color: RefColors.success),
                ]),
              ),
            ),
          ]),
        ),
      );
}

class _Distribution extends StatelessWidget {
  const _Distribution();
  static const parts = [
    ('Equity', 0.48, RefColors.primary),
    ('Debt', 0.27, RefColors.secondary),
    ('Hybrid', 0.15, RefColors.warning),
    ('Others', 0.10, RefColors.muted),
  ];
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: RefColors.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: RefColors.border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Investment distribution', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          Row(children: [
            Semantics(
              label: 'Distribution: equity 48%, debt 27%, hybrid 15%, others 10%',
              child: CustomPaint(size: const Size.square(92), painter: _DonutPainter(parts.map((p) => (p.$2, p.$3)).toList())),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(children: [
                for (final p in parts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: p.$3, borderRadius: BorderRadius.circular(2))),
                      const SizedBox(width: 6),
                      Text(p.$1, style: const TextStyle(fontSize: 12)),
                      const Spacer(),
                      Text('${(p.$2 * 100).round()}%', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    ]),
                  ),
              ]),
            ),
          ]),
        ]),
      );
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.parts);
  final List<(double, Color)> parts;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(8);
    var start = -math.pi / 2;
    for (final (v, color) in parts) {
      final sweep = v * 2 * math.pi;
      canvas.drawArc(rect, start, sweep - 0.04, false, Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => false;
}

class _FundList extends StatelessWidget {
  const _FundList({this.onOpen});
  final VoidCallback? onOpen;
  static const funds = [
    ('Bluechip Equity Fund', '+14.2%', true),
    ('Short Term Debt Fund', '+6.8%', true),
    ('Balanced Advantage Fund', '−1.4%', false),
  ];
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: RefColors.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: RefColors.border)),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (var i = 0; i < funds.length; i++)
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onOpen,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(border: i < funds.length - 1 ? const Border(bottom: BorderSide(color: Color(0xFFEEF1F6))) : null),
                  child: Row(children: [
                    Expanded(child: Text(funds[i].$1, style: const TextStyle(fontSize: 12))),
                    Text(funds[i].$2, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: funds[i].$3 ? RefColors.success : RefColors.error)),
                    if (onOpen != null) const Icon(Icons.chevron_right, size: 16, color: RefColors.text2),
                  ]),
                ),
              ),
            ),
        ]),
      );
}

class _BottomNav extends StatelessWidget {
  const _BottomNav();
  @override
  Widget build(BuildContext context) => Container(
        height: 54,
        decoration: const BoxDecoration(color: RefColors.surface, border: Border(top: BorderSide(color: RefColors.border))),
        child: const Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
          Text('Home', style: TextStyle(fontSize: 10, color: RefColors.text2)),
          Text('Portfolio', style: TextStyle(fontSize: 10, color: RefColors.primary, fontWeight: FontWeight.w600)),
          Text('Explore', style: TextStyle(fontSize: 10, color: RefColors.text2)),
          Text('Profile', style: TextStyle(fontSize: 10, color: RefColors.text2)),
        ]),
      );
}

/// Second sample screen for the full-screen prototype flow.
class GeneratedFundDetailScreen extends StatefulWidget {
  const GeneratedFundDetailScreen({super.key, required this.onBack});
  final VoidCallback onBack;
  @override
  State<GeneratedFundDetailScreen> createState() => _GeneratedFundDetailScreenState();
}

class _GeneratedFundDetailScreenState extends State<GeneratedFundDetailScreen> {
  String period = '1Y';
  @override
  Widget build(BuildContext context) {
    return DefaultTextStyle(
      style: const TextStyle(color: RefColors.text, fontSize: 13, fontFamily: 'Poppins', fontFamilyFallback: [kSans]),
      child: ColoredBox(
        color: RefColors.background,
        child: Column(children: [
          Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: const BoxDecoration(color: RefColors.surface, border: Border(bottom: BorderSide(color: RefColors.border))),
            child: Row(children: [
              IconButton(onPressed: widget.onBack, icon: const Icon(Icons.arrow_back, color: RefColors.text), tooltip: 'Back'),
              const Text('Fund details', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ]),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.all(14), children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: RefColors.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: RefColors.border)),
                child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Bluechip Equity Fund', style: TextStyle(fontWeight: FontWeight.w600)),
                  Text('Direct · Growth · Very high risk', style: TextStyle(fontSize: 11, color: RefColors.text2)),
                  SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: _Stat('NAV', '₹ 84.21')),
                    Expanded(child: _Stat('Invested', '₹ 3,00,000')),
                    Expanded(child: _Stat('Returns', '+14.2%', color: RefColors.success)),
                  ]),
                ]),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 6, children: [
                for (final p in const ['1Y', '3Y', '5Y'])
                  ChoiceChip(
                    label: Text(p, style: TextStyle(fontSize: 11, color: p == period ? Colors.white : RefColors.text)),
                    selected: p == period,
                    showCheckmark: false,
                    selectedColor: RefColors.primary,
                    backgroundColor: RefColors.border,
                    side: BorderSide.none,
                    onSelected: (_) => setState(() => period = p),
                  ),
              ]),
              const SizedBox(height: 12),
              Container(
                height: 120,
                decoration: BoxDecoration(color: RefColors.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: RefColors.border)),
                child: CustomPaint(painter: _LinePainter(period)),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: RefColors.primary, minimumSize: const Size.fromHeight(44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                onPressed: widget.onBack,
                child: const Text('Invest more', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.k, this.v, {this.color});
  final String k;
  final String v;
  final Color? color;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(k, style: const TextStyle(fontSize: 10, color: RefColors.text2)),
        Text(v, style: TextStyle(fontSize: 12, color: color)),
      ]);
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.period);
  final String period;
  @override
  void paint(Canvas canvas, Size size) {
    final seed = period.codeUnitAt(0);
    final pts = <Offset>[];
    for (var i = 0; i <= 8; i++) {
      final x = 12 + (size.width - 24) * i / 8;
      final y = size.height - 16 - (size.height - 32) * (i / 8) * (0.7 + 0.3 * math.sin(i + seed));
      pts.add(Offset(x, y.clamp(12, size.height - 12)));
    }
    final path = Path()..addPolygon(pts, false);
    canvas.drawPath(path, Paint()
      ..color = RefColors.primary
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_LinePainter old) => old.period != period;
}
