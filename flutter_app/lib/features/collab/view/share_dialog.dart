import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../view_model/collab_view_models.dart';

/// Owner: share one chat with named colleagues, to view or to comment.
Future<void> showShareDialog(BuildContext context, Chat chat) => showDialog<void>(context: context, builder: (_) => _ShareDialog(chat: chat));

class _ShareDialog extends ConsumerStatefulWidget {
  const _ShareDialog({required this.chat});
  final Chat chat;
  @override
  ConsumerState<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends ConsumerState<_ShareDialog> {
  final _email = TextEditingController();
  SharePermission permission = SharePermission.comment;
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _email.addListener(() => setState(() => error = null));
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_email.text.trim().isEmpty || busy) return;
    setState(() => busy = true);
    final err = await ref.read(sharesViewModelProvider(widget.chat.id).notifier).share(_email.text.trim(), permission);
    if (!mounted) return;
    setState(() {
      busy = false;
      error = err;
    });
    if (err == null) _email.clear();
  }

  Future<void> _set(ChatShare s, SharePermission p) async {
    final err = await ref.read(sharesViewModelProvider(widget.chat.id).notifier).share(s.email, p);
    if (err != null && mounted) showStudioSnack(context, err);
  }

  Future<void> _remove(ChatShare s) async {
    final err = await ref.read(sharesViewModelProvider(widget.chat.id).notifier).unshare(s.id);
    if (err != null && mounted) showStudioSnack(context, err);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final shares = ref.watch(sharesViewModelProvider(widget.chat.id));
    Widget permissionMenu(SharePermission value, ValueChanged<SharePermission> onChanged) => DropdownButton<SharePermission>(
          value: value,
          underline: const SizedBox.shrink(),
          isDense: true,
          style: TextStyle(fontSize: 12, color: c.text),
          items: [for (final p in const [SharePermission.view, SharePermission.comment]) DropdownMenuItem(value: p, child: Text(p.label))],
          onChanged: (p) => p == null ? null : onChanged(p),
        );

    return AlertDialog(
      title: Text('Share “${widget.chat.title}”'),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Colleagues see every revision and can fork a copy into their own chats. Only you can generate, rename or delete.', style: TextStyle(fontSize: 12, height: 1.5, color: c.text2)),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _email,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                onSubmitted: (_) => _add(),
                decoration: InputDecoration(hintText: 'Work email', errorText: error, errorMaxLines: 2),
              ),
            ),
            const SizedBox(width: 8),
            permissionMenu(permission, (p) => setState(() => permission = p)),
            const SizedBox(width: 8),
            StudioButton(label: 'Share', kind: BtnKind.primary, dense: true, busy: busy, onPressed: _email.text.trim().isEmpty ? null : _add),
          ]),
          const SizedBox(height: 16),
          const MonoLabel('People with access'),
          const SizedBox(height: 6),
          shares.when(
            loading: () => const SkeletonLines(count: 2),
            error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(sharesViewModelProvider(widget.chat.id))),
            data: (list) => list.isEmpty
                ? Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text('Only you. Add a colleague’s email above.', style: TextStyle(fontSize: 12, color: c.text3)))
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView(shrinkWrap: true, children: [
                      for (final s in list)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(children: [
                            Initials(s.name.split(' ').where((p) => p.isNotEmpty).map((p) => p[0]).take(2).join().toUpperCase(), size: 28),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(s.name, overflow: TextOverflow.ellipsis),
                                Text(s.email, style: mono(context, size: 11, color: c.text3), overflow: TextOverflow.ellipsis),
                              ]),
                            ),
                            permissionMenu(s.permission, (p) => _set(s, p)),
                            StudioIconButton(icon: Icons.close, tooltip: 'Remove access', size: 28, onPressed: () => _remove(s)),
                          ]),
                        ),
                    ]),
                  ),
          ),
        ]),
      ),
      actions: [StudioButton(label: 'Done', kind: BtnKind.ghost, onPressed: () => Navigator.pop(context))],
    );
  }
}
