import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../workspace/view/generated_screen.dart';
import '../../workspace/view_model/workspace_view_model.dart';

/// Full-screen interactive prototype. Taps navigate between generated
/// screens; Esc goes back to the workspace.
class PreviewView extends ConsumerStatefulWidget {
  const PreviewView({super.key, required this.chatId});
  final String chatId;
  @override
  ConsumerState<PreviewView> createState() => _PreviewViewState();
}

class _PreviewViewState extends ConsumerState<PreviewView> {
  int screen = 0;
  static const sheets = [('01', 'Portfolio summary'), ('02', 'Fund details'), ('03', 'Invest amount'), ('04', 'Confirmation')];

  void _exit() => context.go(Routes.chat(widget.chatId));

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final rev = ref.watch(shownRevisionProvider(widget.chatId));
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    final device = ref.watch(previewSettingsProvider).device;

    final phone = Container(
      width: 340,
      height: 700,
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF23272D), width: 7),
        borderRadius: BorderRadius.circular(30),
        boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 40, offset: Offset(0, 16))],
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        transitionBuilder: (child, a) => SlideTransition(
          position: Tween(begin: const Offset(0.08, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: FadeTransition(opacity: a, child: child),
        ),
        child: screen == 0
            ? GeneratedPortfolioScreen(key: const ValueKey(0), layout: rev?.layout ?? chat?.current?.layout ?? GeneratedPortfolioScreen.defaultLayout, showTags: false, onOpenFund: () => setState(() => screen = 1))
            : GeneratedFundDetailScreen(key: const ValueKey(1), onBack: () => setState(() => screen = 0)),
      ),
    );

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _exit},
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: const Color(0xFF0B0D10),
          body: SafeArea(
            child: Column(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  StudioButton(label: 'Exit full screen', icon: Icons.close, dense: true, onPressed: _exit, tooltip: 'Esc'),
                  Text('${chat?.title ?? ''} · REV ${rev?.id ?? '—'} · ${sheets.length} screens', style: mono(context, color: c.text3)),
                  Text('${device.label} preview', style: mono(context, color: c.text3)),
                ]),
              ),
              Expanded(
                child: LayoutBuilder(builder: (context, box) {
                  final index = _SheetIndex(current: screen > 1 ? 1 : screen, onPick: (i) => setState(() => screen = i > 1 ? 1 : i));
                  final fitted = FittedBox(fit: BoxFit.scaleDown, child: Padding(padding: const EdgeInsets.all(24), child: phone));
                  if (box.maxWidth < 700) return Column(children: [Expanded(child: fitted), SizedBox(height: 120, child: index)]);
                  return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Flexible(child: fitted),
                    const SizedBox(width: 48),
                    SizedBox(width: 260, child: index),
                  ]);
                }),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _SheetIndex extends StatelessWidget {
  const _SheetIndex({required this.current, required this.onPick});
  final int current;
  final ValueChanged<int> onPick;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return ListView(
      padding: const EdgeInsets.all(12),
      shrinkWrap: true,
      children: [
        const MonoLabel('Sheet index'),
        const SizedBox(height: 10),
        for (var i = 0; i < _PreviewViewState.sheets.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              onTap: () => onPick(i),
              borderRadius: BorderRadius.circular(6),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: c.bg1, border: Border.all(color: i == current ? c.accent : c.line), borderRadius: BorderRadius.circular(6)),
                child: Row(children: [
                  Text(_PreviewViewState.sheets[i].$1, style: mono(context, size: 11, color: i == current ? c.accent : c.text3)),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_PreviewViewState.sheets[i].$2)),
                ]),
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text('Buttons, tabs and lists work here. Navigation follows the routes the AI added.', style: TextStyle(fontSize: 12, height: 1.5, color: c.text3)),
      ],
    );
  }
}
