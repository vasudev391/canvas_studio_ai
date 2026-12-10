import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../view_model/workspace_view_model.dart';

enum _Tab { chat, properties, code }

/// Right panel: AI chat, properties of the selected component, and code.
class ChatPanel extends ConsumerStatefulWidget {
  const ChatPanel({super.key, required this.chatId, this.onSent});
  final String chatId;
  final VoidCallback? onSent; // narrow layout jumps back to the preview
  @override
  ConsumerState<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends ConsumerState<ChatPanel> {
  _Tab tab = _Tab.chat;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 200) return const SizedBox.shrink(); // mid-animation
      return Column(children: [
        Container(
          height: 44,
          padding: const EdgeInsets.only(left: 8, right: 6),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
          child: Row(children: [
            for (final t in _Tab.values) _TabButton(label: switch (t) { _Tab.chat => 'Chat', _Tab.properties => 'Properties', _Tab.code => 'Code' }, on: tab == t, onTap: () => setState(() => tab = t)),
            const Spacer(),
            if (widget.onSent == null) StudioIconButton(icon: Icons.keyboard_double_arrow_right, tooltip: 'Collapse chat panel', size: 30, onPressed: ref.read(previewSettingsProvider.notifier).toggleChatPanel),
          ]),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: switch (tab) {
              _Tab.chat => _ChatTab(key: const ValueKey('chat'), chatId: widget.chatId, onSent: widget.onSent),
              _Tab.properties => _PropertiesTab(key: const ValueKey('props'), chatId: widget.chatId),
              _Tab.code => _CodeTab(key: const ValueKey('code'), chatId: widget.chatId),
            },
          ),
        ),
      ]);
    });
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Semantics(
      selected: on,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? c.accent : Colors.transparent, width: 2))),
          child: Text(label, style: TextStyle(color: on ? c.text : c.text3)),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- Chat tab

class _ChatTab extends ConsumerStatefulWidget {
  const _ChatTab({super.key, required this.chatId, this.onSent});
  final String chatId;
  final VoidCallback? onSent;
  @override
  ConsumerState<_ChatTab> createState() => _ChatTabState();
}

class _ChatTabState extends ConsumerState<_ChatTab> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  int _lastCount = 0;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
      }
    });
  }

  void _send() {
    final text = _input.text;
    if (text.trim().isEmpty || ref.read(workspaceViewModelProvider(widget.chatId)).generating) return;
    _input.clear();
    ref.read(workspaceViewModelProvider(widget.chatId).notifier).send(text);
    widget.onSent?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final chat = ref.watch(chatByIdProvider(widget.chatId));
    final ws = ref.watch(workspaceViewModelProvider(widget.chatId));
    final vm = ref.read(workspaceViewModelProvider(widget.chatId).notifier);
    if (chat == null) return const SizedBox.shrink();
    final msgs = chat.messages;
    final steps = msgs.fold<int>(0, (n, m) => n + m.steps.length);
    if (msgs.length + steps != _lastCount) {
      _lastCount = msgs.length + steps;
      _scrollToEnd();
    }

    return Column(children: [
      Expanded(
        child: msgs.isEmpty
            ? Center(child: Text('Describe a screen to start.', style: TextStyle(color: c.text3)))
            : ListView.separated(
                controller: _scroll,
                padding: const EdgeInsets.all(16),
                itemCount: msgs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 16),
                itemBuilder: (context, i) => _MessageView(chatId: widget.chatId, msg: msgs[i]),
              ),
      ),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            child: ws.selected == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      Container(width: 6, height: 6, color: c.accent),
                      const SizedBox(width: 8),
                      Text('Editing ', style: TextStyle(fontSize: 12, color: c.text3)),
                      Flexible(child: Text(ws.selected!, overflow: TextOverflow.ellipsis, style: mono(context, color: c.text))),
                      const Spacer(),
                      StudioIconButton(icon: Icons.close, tooltip: 'Clear selection', size: 24, onPressed: () => vm.select(null)),
                    ]),
                  ),
          ),
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter): _send,
              const SingleActivator(LogicalKeyboardKey.enter, control: true): _send,
              const SingleActivator(LogicalKeyboardKey.enter, meta: true): _send,
            },
            child: TextField(
              controller: _input,
              focusNode: _focus,
              minLines: 2,
              maxLines: 6,
              textInputAction: TextInputAction.newline,
              style: const TextStyle(fontSize: 13, height: 1.45),
              decoration: InputDecoration(
                labelText: 'Ask for a change',
                hintText: ws.selected == null ? 'e.g. Add a filter for fund category' : 'e.g. Show returns as a percentage next to the amount',
                alignLabelWithHint: true,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                _Chip(label: 'Screenshot', icon: Icons.image_outlined, onTap: () => context.go(Routes.screenshot)),
                _Chip(label: 'SRS', icon: Icons.description_outlined, onTap: () => context.go(Routes.srs)),
                _Chip(label: ref.watch(projectNameProvider(chat.projectId)), reference: true, onTap: () => context.go(Routes.analysis(chat.projectId))),
                _Chip(
                  label: ref.watch(activeLlmProvider)?.name ?? 'Set up AI model',
                  icon: Icons.memory,
                  onTap: () => context.go(Routes.aiModels),
                ),
              ]),
            ),
            const SizedBox(width: 8),
            StudioButton(label: 'Send', kind: BtnKind.primary, dense: true, busy: ws.generating, onPressed: _send, tooltip: 'Enter to send · Shift+Enter for a new line'),
          ]),
        ]),
      ),
    ]);
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, this.icon, this.onTap, this.reference = false});
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool reference;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final col = reference ? c.reference : c.text2;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(border: Border.all(color: reference ? c.reference.withAlpha(90) : c.line), borderRadius: BorderRadius.circular(14)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (reference) ...[const Diamond(size: 6), const SizedBox(width: 6)],
          if (icon != null) ...[Icon(icon, size: 14, color: col), const SizedBox(width: 5)],
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 150), child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: col))),
        ]),
      ),
    );
  }
}

class _MessageView extends ConsumerWidget {
  const _MessageView({required this.chatId, required this.msg});
  final String chatId;
  final ChatMessage msg;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final vm = ref.read(workspaceViewModelProvider(chatId).notifier);
    final projectName = ref.watch(projectNameProvider(ref.watch(chatByIdProvider(chatId))?.projectId ?? ''));
    if (msg.sender == Sender.user) {
      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(color: c.bg2, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
            child: SelectableText(msg.text, style: const TextStyle(height: 1.5)),
          ),
        ),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      builder: (context, t, child) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 6 * (1 - t)), child: child)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (msg.revision != null) MonoLabel('REV ${msg.revision} · $projectName', color: c.reference),
        if (msg.pending) MonoLabel('Generating', color: c.accent),
        const SizedBox(height: 6),
        if (!msg.pending) SelectableText(msg.text, style: const TextStyle(height: 1.5)),
        if (msg.reused.isNotEmpty || msg.created.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (msg.reused.isNotEmpty) Text.rich(TextSpan(children: [
                TextSpan(text: '◆ reused  ', style: mono(context, size: 11, color: c.reference)),
                TextSpan(text: msg.reused.join(', '), style: mono(context, size: 11)),
              ])),
              if (msg.created.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text.rich(TextSpan(children: [
                  TextSpan(text: '◇ new     ', style: mono(context, size: 11, color: c.accent)),
                  TextSpan(text: '${msg.created.join(', ')} → lib/widgets/', style: mono(context, size: 11)),
                ])),
              ],
            ]),
          ),
        ],
        if (msg.steps.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final st in msg.steps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                SizedBox(
                  width: 16,
                  child: st.done
                      ? Icon(Icons.check, size: 14, color: c.success)
                      : SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: c.accent)),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(st.label, style: TextStyle(fontSize: 12, color: c.text2))),
              ]),
            ),
        ],
        if (!msg.pending && msg.revision != null) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            _Chip(label: 'Compare', onTap: () => context.go(Routes.versions(chatId))),
            _Chip(label: 'Explain structure', onTap: () => vm.send('Explain the widget structure of this screen')),
            _Chip(label: '2 alternatives', onTap: () => vm.send('Give me 2 alternative layouts')),
          ]),
        ],
      ]),
    );
  }
}

// ---------------------------------------------------------- Properties tab

class _PropertiesTab extends ConsumerStatefulWidget {
  const _PropertiesTab({super.key, required this.chatId});
  final String chatId;
  @override
  ConsumerState<_PropertiesTab> createState() => _PropertiesTabState();
}

class _PropertiesTabState extends ConsumerState<_PropertiesTab> {
  final Map<String, String> values = {
    'Background': 'primary → primaryDark',
    'Padding': 'AppSpacing.md · 14',
    'Radius': '12',
    'Title style': 'AppTextStyles.h1',
  };
  static const options = {
    'Background': ['primary → primaryDark', 'primary', 'surface'],
    'Padding': ['AppSpacing.md · 14', 'AppSpacing.lg · 16'],
    'Radius': ['12', '8'],
    'Title style': ['AppTextStyles.h1', 'AppTextStyles.title'],
  };
  int alt = 0;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final ws = ref.watch(workspaceViewModelProvider(widget.chatId));
    final vm = ref.read(workspaceViewModelProvider(widget.chatId).notifier);
    final sel = ws.selected;
    if (sel == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text('Click a part of the preview to see and change its properties.', textAlign: TextAlign.center, style: TextStyle(color: c.text3, height: 1.5)),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(sel, style: mono(context, size: 14, color: c.text)),
      const SizedBox(height: 4),
      Row(children: [
        const Diamond(size: 6),
        const SizedBox(width: 6),
        Expanded(child: Text('wraps NJCard · lib/widgets/nj_card.dart', style: TextStyle(fontSize: 12, color: c.reference))),
      ]),
      const SizedBox(height: 20),
      const MonoLabel('Style · theme tokens only'),
      const SizedBox(height: 8),
      for (final k in options.keys)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(child: Text(k, style: TextStyle(fontSize: 12, color: c.text2))),
            Container(
              height: 32,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(color: c.bg2, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(5)),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: values[k],
                  isDense: true,
                  dropdownColor: c.bg2,
                  style: mono(context, color: c.text),
                  items: [for (final o in options[k]!) DropdownMenuItem(value: o, child: Text(o))],
                  onChanged: (v) => setState(() => values[k] = v!),
                ),
              ),
            ),
          ]),
        ),
      const SizedBox(height: 20),
      const MonoLabel('Replace with a project widget'),
      const SizedBox(height: 8),
      for (final w in const [('SummaryTile', 12), ('StatCard', 8)])
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: InkWell(
            onTap: () => vm.send('Replace $sel with ${w.$1}'),
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
              child: Row(children: [
                const Diamond(size: 6),
                const SizedBox(width: 8),
                Text(w.$1, style: mono(context, color: c.reference)),
                const Spacer(),
                Text('used ${w.$2}×', style: TextStyle(fontSize: 12, color: c.text3)),
              ]),
            ),
          ),
        ),
      const SizedBox(height: 20),
      Row(children: [
        const Expanded(child: MonoLabel('Alternatives')),
        StudioButton(label: 'More', icon: Icons.refresh, dense: true, kind: BtnKind.ghost, onPressed: () => vm.send('More alternatives for $sel')),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        for (var i = 0; i < 3; i++) ...[
          Expanded(
            child: Semantics(
              button: true,
              selected: alt == i,
              label: 'Alternative ${i + 1}',
              child: InkWell(
                onTap: () => setState(() => alt = i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  height: 64,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: c.bg2, border: Border.all(color: alt == i ? c.accent : c.line), borderRadius: BorderRadius.circular(6)),
                  child: _AltSketch(i),
                ),
              ),
            ),
          ),
          if (i < 2) const SizedBox(width: 8),
        ],
      ]),
      const SizedBox(height: 20),
      Wrap(spacing: 8, runSpacing: 8, children: [
        StudioButton(label: 'Apply', kind: BtnKind.primary, dense: true, busy: ws.generating, onPressed: () => vm.send('Apply property changes to $sel: ${values.entries.map((e) => '${e.key}=${e.value}').join(', ')}')),
        StudioButton(label: 'Compare', dense: true, onPressed: () => context.go(Routes.versions(widget.chatId))),
        StudioButton(label: 'Revert', icon: Icons.undo, dense: true, kind: BtnKind.ghost, onPressed: vm.undo),
      ]),
    ]);
  }
}

class _AltSketch extends StatelessWidget {
  const _AltSketch(this.i);
  final int i;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    Widget bar(double w, Color col, {double h = 8}) => FractionallySizedBox(widthFactor: w, child: Container(height: h, color: col));
    return switch (i) {
      0 => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [bar(0.6, const Color(0xFF1F4FB8), h: 10), bar(0.9, c.lineStrong), bar(0.8, c.lineStrong)]),
      1 => Row(children: [Expanded(child: Container(color: const Color(0xFF1F4FB8))), const SizedBox(width: 4), Expanded(child: Column(children: [Expanded(child: Container(color: c.lineStrong)), const SizedBox(height: 4), Expanded(child: Container(color: c.lineStrong))]))]),
      _ => Row(children: [Container(width: 18, height: 18, decoration: const BoxDecoration(color: Color(0xFF3FA7A0), shape: BoxShape.circle)), const SizedBox(width: 6), Expanded(child: Container(height: 10, color: c.lineStrong))]),
    };
  }
}

// ---------------------------------------------------------------- Code tab

class _CodeTab extends ConsumerWidget {
  const _CodeTab({super.key, required this.chatId});
  final String chatId;

  String _code(String title, String rev, String project) => '''// $title · REV $rev
// Reference: $project
import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../widgets/app_scaffold.dart';
import '../../widgets/nj_card.dart';
import '../../widgets/amount_text.dart';

class PortfolioSummaryScreen extends StatelessWidget {
  const PortfolioSummaryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Portfolio',
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: const [
          InvestmentSummaryCard(),
          SizedBox(height: AppSpacing.sm),
          DistributionCard(),
          SizedBox(height: AppSpacing.sm),
          FundList(),
        ],
      ),
    );
  }
}''';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final chat = ref.watch(chatByIdProvider(chatId));
    final rev = ref.watch(shownRevisionProvider(chatId));
    final code = _code(chat?.title ?? '', rev?.id ?? '—', ref.watch(projectNameProvider(chat?.projectId ?? '')));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 0),
        child: Row(children: [
          Expanded(child: Text('portfolio_summary_screen.dart', style: mono(context, color: c.text), overflow: TextOverflow.ellipsis)),
          StudioButton(label: 'Copy', icon: Icons.copy, dense: true, kind: BtnKind.ghost, onPressed: () {
            Clipboard.setData(ClipboardData(text: code));
            showStudioSnack(context, 'Code copied');
          }),
        ]),
      ),
      Expanded(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: c.bg0, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
          child: SingleChildScrollView(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(code, style: mono(context, size: 12, color: c.text2).copyWith(height: 1.6)),
            ),
          ),
        ),
      ),
    ]);
  }
}
