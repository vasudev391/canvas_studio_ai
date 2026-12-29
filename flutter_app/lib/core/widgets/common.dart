import 'package:flutter/material.dart';

import '../theme/studio_colors.dart';

/// Width breakpoints, based on the window size (not the device type).
class Breakpoints {
  static const double phone = 700; // below: bottom tabs
  static const double desktop = 1100; // above: sidebar + chat panel side by side
}

enum LayoutSize { phone, tablet, desktop }

LayoutSize layoutSizeOf(double width) => width < Breakpoints.phone
    ? LayoutSize.phone
    : width < Breakpoints.desktop
        ? LayoutSize.tablet
        : LayoutSize.desktop;

/// The app mark: a registration cross in a circle.
class StudioMark extends StatelessWidget {
  const StudioMark({super.key, this.size = 16});
  final double size;
  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _MarkPainter(StudioColors.of(context).accent),
      );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final c = s.center(Offset.zero);
    canvas.drawCircle(c, s.width * 0.28, p);
    canvas.drawLine(Offset(c.dx, 0), Offset(c.dx, s.height), p);
    canvas.drawLine(Offset(0, c.dy), Offset(s.width, c.dy), p);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}

/// Small uppercase monospace label used for section headings.
class MonoLabel extends StatelessWidget {
  const MonoLabel(this.text, {super.key, this.color});
  final String text;
  final Color? color;
  @override
  Widget build(BuildContext context) => Text(
        text.toUpperCase(),
        style: mono(context, size: 11, color: color ?? StudioColors.of(context).text3).copyWith(letterSpacing: 0.9),
      );
}

/// ◆ = from the reference project, ◇ = new.
class Diamond extends StatelessWidget {
  const Diamond({super.key, this.reference = true, this.active = true, this.size = 8});
  final bool reference;
  final bool active;
  final double size;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final color = !active ? c.lineStrong : (reference ? c.reference : c.accent);
    return Transform.rotate(
      angle: 0.785398,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(border: Border.all(color: color, width: 1.5)),
      ),
    );
  }
}

enum BtnKind { primary, outline, ghost, danger }

/// Studio button with hover feedback on desktop/web and a 44px touch target
/// on phones.
class StudioButton extends StatefulWidget {
  const StudioButton({
    super.key,
    required this.label,
    this.onPressed,
    this.kind = BtnKind.outline,
    this.icon,
    this.dense = false,
    this.expand = false,
    this.busy = false,
    this.tooltip,
  });
  final String label;
  final VoidCallback? onPressed;
  final BtnKind kind;
  final IconData? icon;
  final bool dense;
  final bool expand;
  final bool busy;
  final String? tooltip;

  @override
  State<StudioButton> createState() => _StudioButtonState();
}

class _StudioButtonState extends State<StudioButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final enabled = widget.onPressed != null && !widget.busy;
    final (Color bg, Color fg, Color border) = switch (widget.kind) {
      BtnKind.primary => (_hover ? Color.lerp(c.accent, Colors.white, 0.1)! : c.accent, c.onAccent, Colors.transparent),
      BtnKind.outline => (_hover ? c.bg2 : Colors.transparent, c.text, c.lineStrong),
      BtnKind.ghost => (_hover ? c.bg2 : Colors.transparent, c.text2, Colors.transparent),
      BtnKind.danger => (_hover ? c.accentTint : Colors.transparent, c.accent, c.accent.withAlpha(110)),
    };
    final h = widget.dense ? 30.0 : 38.0;
    Widget child = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      height: h,
      padding: EdgeInsets.symmetric(horizontal: widget.dense ? 10 : 14),
      decoration: BoxDecoration(
        color: enabled ? bg : bg.withAlpha(90),
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (widget.busy) ...[
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: fg)),
            const SizedBox(width: 8),
          ] else if (widget.icon != null) ...[
            Icon(widget.icon, size: 16, color: enabled ? fg : c.text3),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              widget.label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: widget.dense ? 12 : 13,
                fontWeight: widget.kind == BtnKind.primary ? FontWeight.w600 : FontWeight.w500,
                color: enabled ? fg : c.text3,
              ),
            ),
          ),
        ],
      ),
    );
    child = Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      child: _Pressable(
        onTap: enabled ? widget.onPressed : null,
        onHover: (on) => setState(() => _hover = on),
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 30), child: child),
      ),
    );
    if (widget.tooltip != null) child = Tooltip(message: widget.tooltip!, child: child);
    return child;
  }
}

/// Something to press: with the mouse, a finger, or Tab and then Enter or Space
/// (it gets a ring while it has the keyboard).
class _Pressable extends StatefulWidget {
  const _Pressable({required this.onTap, required this.onHover, required this.child, this.onSecondary});
  final VoidCallback? onTap;
  final VoidCallback? onSecondary; // right click or long press
  final ValueChanged<bool> onHover;
  final Widget child;
  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _focused = false;

  void _press(Intent _) => widget.onTap?.call();

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return MouseRegion(
      onEnter: (_) => widget.onHover(true),
      onExit: (_) => widget.onHover(false),
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowFocusHighlight: (on) => setState(() => _focused = on),
        // Enter is a ButtonActivateIntent in browsers.
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: _press), ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(onInvoke: _press)},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onSecondaryTap: widget.onSecondary,
          onLongPress: widget.onSecondary,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: _focused ? Border.all(color: StudioColors.of(context).reference, width: 2) : null),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Square icon button used in rails and toolbars.
class StudioIconButton extends StatefulWidget {
  const StudioIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.selected = false,
    this.size = 36,
    this.leftMarker = false,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final double size;
  final bool leftMarker; // orange bar on the left (activity rail)

  @override
  State<StudioIconButton> createState() => _StudioIconButtonState();
}

class _StudioIconButtonState extends State<StudioIconButton> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final on = widget.selected;
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Semantics(
        button: true,
        selected: on,
        label: widget.tooltip,
        child: _Pressable(
          onTap: widget.onPressed,
          onHover: (on) => setState(() => _hover = on),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              color: _hover || (on && !widget.leftMarker) ? c.bg2 : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
              border: widget.leftMarker && on ? Border(left: BorderSide(color: c.accent, width: 2)) : null,
            ),
            child: Icon(widget.icon, size: 18, color: on || _hover ? c.text : c.text2),
          ),
        ),
      ),
    );
  }
}

/// Bordered panel section with an optional title row.
class Panel extends StatelessWidget {
  const Panel({super.key, this.title, this.trailing, required this.child, this.padding = const EdgeInsets.all(18), this.dashed = false});
  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;
  final bool dashed;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: dashed ? Colors.transparent : c.bg1,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: dashed ? c.lineStrong : c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null) ...[
            Row(children: [
              Expanded(child: Text(title!, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
              if (trailing != null) trailing!,
            ]),
            const SizedBox(height: 14),
          ],
          Material(type: MaterialType.transparency, child: child), // switches and list rows draw their highlight on it
        ],
      ),
    );
  }
}

/// Builds the first [step] items and more on request, for items that each cost
/// a lot (a live preview runs a whole page).
class ShowMore extends StatefulWidget {
  const ShowMore({super.key, required this.total, required this.builder, this.step = 12});
  final int total;
  final int step;
  final Widget Function(int count) builder;
  @override
  State<ShowMore> createState() => _ShowMoreState();
}

class _ShowMoreState extends State<ShowMore> {
  late int shown = widget.step;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        widget.builder(widget.total < shown ? widget.total : shown),
        if (widget.total > shown) ...[
          const SizedBox(height: 16),
          Center(child: StudioButton(label: 'Show more (${widget.total - shown} left)', onPressed: () => setState(() => shown += widget.step))),
        ],
      ]);
}

/// Segmented control (Mobile / Tablet / Desktop, etc.).
class Segmented<T> extends StatelessWidget {
  const Segmented({super.key, required this.values, required this.selected, required this.label, required this.onChanged});
  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onChanged;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final v in values)
            Semantics(
              button: true,
              selected: v == selected,
              child: InkWell(
                onTap: () => onChanged(v),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  color: v == selected ? c.line : Colors.transparent,
                  child: Text(label(v), style: TextStyle(fontSize: 12, color: v == selected ? c.text : c.text3)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Page heading: mono kicker + title + optional description.
class PageHeading extends StatelessWidget {
  const PageHeading({super.key, required this.kicker, required this.title, this.description, this.actions = const [], this.kickerColor});
  final String kicker;
  final String title;
  final String? description;
  final List<Widget> actions;
  final Color? kickerColor;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Wrap(
      spacing: 16,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.end,
      alignment: WrapAlignment.spaceBetween,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              MonoLabel(kicker, color: kickerColor),
              const SizedBox(height: 6),
              Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600, height: 1.2)),
              if (description != null) ...[
                const SizedBox(height: 8),
                Text(description!, style: TextStyle(color: c.text2, height: 1.5)),
              ],
            ],
          ),
        ),
        if (actions.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: actions),
      ],
    );
  }
}

/// A scrollbar that is always visible and can be pulled. [builder] must give
/// the controller to its scroll view: a Scrollbar without one moves nothing.
class ScrollArea extends StatefulWidget {
  const ScrollArea({super.key, required this.builder});
  final Widget Function(ScrollController controller) builder;
  @override
  State<ScrollArea> createState() => _ScrollAreaState();
}

class _ScrollAreaState extends State<ScrollArea> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(
        controller: _controller,
        thumbVisibility: true,
        interactive: true,
        thickness: 10,
        // Without this, computers add a second scrollbar on top.
        child: ScrollConfiguration(behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false), child: widget.builder(_controller)),
      );
}

/// Scrollable page body with a max width, padding that shrinks on phones.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.maxWidth = 1240});
  final List<Widget> children;
  final double maxWidth;
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final pad = box.maxWidth < Breakpoints.phone ? 16.0 : 40.0;
      return ScrollArea(
        builder: (controller) => SingleChildScrollView(
          controller: controller,
          padding: EdgeInsets.fromLTRB(pad, pad * 0.8, pad, pad),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
            ),
          ),
        ),
      );
    });
  }
}

/// The faint drafting-paper grid behind previews.
class DraftingGrid extends StatelessWidget {
  const DraftingGrid({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return CustomPaint(painter: _GridPainter(c.sheet, c.gridLine), child: child);
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter(this.bg, this.line);
  final Color bg;
  final Color line;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final p = Paint()..color = line;
    for (double x = 0; x < size.width; x += 24) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 1, size.height), p);
    }
    for (double y = 0; y < size.height; y += 24) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), p);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.bg != bg || old.line != line;
}

/// Status dot + text.
class StatusText extends StatelessWidget {
  const StatusText(this.text, this.color, {super.key});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Flexible(child: Text(text, style: TextStyle(color: color, fontSize: 12), overflow: TextOverflow.ellipsis)),
      ]);
}

/// Avatar with initials.
class Initials extends StatelessWidget {
  const Initials(this.text, {super.key, this.size = 28});
  final String text;
  final double size;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: c.line, shape: BoxShape.circle),
      child: Text(text, style: TextStyle(fontSize: size * 0.38, fontWeight: FontWeight.w600, color: c.text)),
    );
  }
}

String timeAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  if (d.inDays < 7) return const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][t.weekday - 1];
  return '${t.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][t.month - 1]}';
}

void showStudioSnack(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: Duration(milliseconds: (text.length * 60).clamp(2000, 8000)), width: MediaQuery.sizeOf(context).width < 480 ? null : 420));
}

/// One row in a sidebar list, with hover and an optional left marker.
class NavRow extends StatefulWidget {
  const NavRow({super.key, required this.label, this.leading, this.trailing, this.selected = false, this.marker = false, this.muted = false, this.onTap, this.onSecondary, this.tooltip});
  final String label;
  final Widget? leading;
  final Widget? trailing;
  final bool selected;
  final bool marker;
  final bool muted;
  final VoidCallback? onTap;
  final VoidCallback? onSecondary;
  final String? tooltip;
  @override
  State<NavRow> createState() => _NavRowState();
}

class _NavRowState extends State<NavRow> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    Widget row = _Pressable(
      onTap: widget.onTap,
      onSecondary: widget.onSecondary,
      onHover: (on) => setState(() => _hover = on),
      child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: widget.selected || _hover ? c.bg2 : Colors.transparent,
            borderRadius: BorderRadius.circular(5),
            border: widget.marker ? Border(left: BorderSide(color: c.accent, width: 2)) : null,
          ),
          child: Row(children: [
            if (widget.leading != null) ...[widget.leading!, const SizedBox(width: 10)],
            Expanded(
              child: Text(
                widget.label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: widget.muted ? 12 : 13, color: widget.muted ? c.text3 : (widget.selected || widget.marker || _hover ? c.text : c.text2)),
              ),
            ),
            if (widget.trailing != null) widget.trailing!,
          ]),
        ),
    );
    if (widget.tooltip != null) row = Tooltip(message: widget.tooltip!, waitDuration: const Duration(milliseconds: 800), child: row);
    return Semantics(button: true, selected: widget.selected || widget.marker, child: row);
  }
}

/// Grey placeholder lines that gently pulse while data loads.
class SkeletonLines extends StatefulWidget {
  const SkeletonLines({super.key, this.count = 4, this.height = 14});
  final int count;
  final double height;
  @override
  State<SkeletonLines> createState() => _SkeletonLinesState();
}

class _SkeletonLinesState extends State<SkeletonLines> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Semantics(
      label: 'Loading',
      child: FadeTransition(
        opacity: Tween(begin: 0.4, end: 1.0).animate(_a),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < widget.count; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: FractionallySizedBox(
                widthFactor: const [0.9, 0.7, 0.8, 0.6][i % 4],
                child: Container(height: widget.height, decoration: BoxDecoration(color: c.bg2, borderRadius: BorderRadius.circular(4))),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Error box with a retry button.
class ErrorPanel extends StatelessWidget {
  const ErrorPanel({super.key, required this.error, this.onRetry});
  final Object error;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Panel(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.error_outline, color: c.accent, size: 18),
              const SizedBox(width: 8),
              const Text('Something went wrong', style: TextStyle(fontWeight: FontWeight.w600)),
            ]),
            const SizedBox(height: 8),
            Text('$error', style: TextStyle(color: c.text2, height: 1.5)),
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              StudioButton(label: 'Try again', icon: Icons.refresh, dense: true, onPressed: onRetry),
            ],
          ]),
        ),
      ),
    );
  }
}
