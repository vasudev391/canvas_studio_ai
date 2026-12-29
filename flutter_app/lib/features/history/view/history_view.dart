import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_client.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../view_model/history_view_model.dart';

/// Search, filter, rename, archive and delete chats.
class HistoryView extends ConsumerWidget {
  const HistoryView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final f = ref.watch(historyViewModelProvider);
    final vm = ref.read(historyViewModelProvider.notifier);
    final groups = ref.watch(historyGroupsProvider);
    final projects = ref.watch(projectsViewModelProvider).value ?? const <ReferenceProject>[];

    return PageBody(maxWidth: 1100, children: [
      const PageHeading(kicker: 'History', title: 'All chats'),
      const SizedBox(height: 18),
      TextFormField(
        initialValue: f.query, // still on from the last visit
        onChanged: vm.setQuery,
        style: const TextStyle(fontSize: 14),
        decoration: const InputDecoration(hintText: 'Search titles and messages', prefixIcon: Icon(Icons.search, size: 18)),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        _FilterMenu<String?>(
          label: f.projectId == null ? 'All projects' : ref.watch(projectNameProvider(f.projectId!)),
          reference: true,
          options: [(null, 'All projects'), for (final p in projects) (p.id, p.name)],
          onSelected: vm.setProject,
        ),
        _FilterMenu<InputKind?>(
          label: f.input == null ? 'Any input' : f.input!.name,
          options: const [(null, 'Any input'), (InputKind.prompt, 'Prompt'), (InputKind.screenshot, 'Screenshot'), (InputKind.srs, 'SRS')],
          onSelected: vm.setInput,
        ),
        FilterChip(
          label: Text('Archived', style: TextStyle(fontSize: 12, color: f.archived ? c.text : c.text2)),
          selected: f.archived,
          onSelected: (_) => vm.toggleArchived(),
          showCheckmark: false,
          selectedColor: c.accentTint,
          backgroundColor: Colors.transparent,
          side: BorderSide(color: f.archived ? c.accent : c.line),
          shape: const StadiumBorder(),
        ),
      ]),
      const SizedBox(height: 16),
      groups.when(
        loading: () => const SkeletonLines(count: 6, height: 20),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(chatsViewModelProvider)),
        data: (g) => g.isEmpty
            ? Padding(padding: const EdgeInsets.all(32), child: Center(child: Text('No chats match.', style: TextStyle(color: c.text3))))
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (title, chats) in g) ...[
                  Padding(padding: const EdgeInsets.fromLTRB(12, 14, 12, 6), child: MonoLabel(title)),
                  for (final ch in chats) _ChatRow(chat: ch),
                ],
              ]),
      ),
    ]);
  }
}

class _FilterMenu<T> extends StatelessWidget {
  const _FilterMenu({required this.label, required this.options, required this.onSelected, this.reference = false});
  final String label;
  final List<(T, String)> options;
  final ValueChanged<T> onSelected;
  final bool reference;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return PopupMenuButton<int>(
      onSelected: (i) => onSelected(options[i].$1),
      itemBuilder: (_) => [for (var i = 0; i < options.length; i++) PopupMenuItem(value: i, child: Text(options[i].$2))],
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(border: Border.all(color: reference ? c.reference.withAlpha(110) : c.line), borderRadius: BorderRadius.circular(16)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: TextStyle(fontSize: 12, color: reference ? c.reference : c.text2)),
          Icon(Icons.expand_more, size: 16, color: c.text3),
        ]),
      ),
    );
  }
}

class _ChatRow extends ConsumerStatefulWidget {
  const _ChatRow({required this.chat});
  final Chat chat;
  @override
  ConsumerState<_ChatRow> createState() => _ChatRowState();
}

class _ChatRowState extends ConsumerState<_ChatRow> {
  bool hover = false;

  Future<void> _rename() async {
    final ctrl = TextEditingController(text: widget.chat.title);
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename chat'),
        content: TextField(controller: ctrl, autofocus: true, onSubmitted: (v) => Navigator.pop(context, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, ctrl.text), child: const Text('Rename')),
        ],
      ),
    );
    ctrl.dispose();
    if (title != null) await _try((chats) => chats.rename(widget.chat.id, title));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this chat?'),
        content: Text('“${widget.chat.title}” and its revisions will be removed. Archive it instead if you may need it later.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) await _try((chats) => chats.delete(widget.chat.id));
  }

  /// Says so when the server refused; the row is then back as it was.
  Future<void> _try(Future<void> Function(ChatsViewModel chats) change) async {
    final messenger = ScaffoldMessenger.of(context); // the row may be gone by then
    try {
      await change(ref.read(chatsViewModelProvider.notifier));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e is ApiException ? e.message : 'That didn’t work: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final ch = widget.chat;
    final kind = switch (ch.input) { InputKind.prompt => 'PROMPT', InputKind.screenshot => 'SCREENSHOT', InputKind.srs => 'SRS' };
    return MouseRegion(
      onEnter: (_) => setState(() => hover = true),
      onExit: (_) => setState(() => hover = false),
      child: InkWell(
        onTap: () => context.go(Routes.chat(ch.id)),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(color: hover ? c.bg1 : null, border: Border(bottom: BorderSide(color: c.line.withAlpha(120)))),
          child: LayoutBuilder(builder: (context, box) {
            final narrow = box.maxWidth < 620;
            return Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(ch.title, style: const TextStyle(fontWeight: FontWeight.w500), overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 3),
                  Text(narrow ? '$kind · ${timeAgo(ch.updated)}' : ch.lastLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.text3)),
                ]),
              ),
              if (!narrow) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(border: Border.all(color: c.lineStrong), borderRadius: BorderRadius.circular(3)),
                  child: Text(kind, style: mono(context, size: 10)),
                ),
                const SizedBox(width: 14),
                SizedBox(width: 170, child: Text('◆ ${ref.watch(projectNameProvider(ch.projectId))}', overflow: TextOverflow.ellipsis, style: mono(context, color: c.reference))),
                SizedBox(width: 64, child: Text(ch.current == null ? '—' : 'REV ${ch.current!.id}', style: mono(context))),
              ],
              PopupMenuButton<String>(
                tooltip: 'More',
                icon: Icon(Icons.more_horiz, size: 18, color: c.text2),
                onSelected: (v) => switch (v) {
                  'rename' => _rename(),
                  'archive' => _try((chats) => chats.toggleArchived(ch.id)),
                  _ => _delete(),
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'archive', child: Text(ch.archived ? 'Unarchive' : 'Archive')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ]);
          }),
        ),
      ),
    );
  }
}
