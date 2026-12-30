import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../view_model/collab_view_models.dart';

/// Who approved the version on screen, and my own approval of it.
class ApprovalButton extends ConsumerStatefulWidget {
  const ApprovalButton({super.key, required this.chatId, required this.revision, this.canApprove = true});
  final String chatId;
  final String revision;
  final bool canApprove;
  @override
  ConsumerState<ApprovalButton> createState() => _ApprovalButtonState();
}

class _ApprovalButtonState extends ConsumerState<ApprovalButton> {
  bool _busy = false;

  Future<void> _set(bool approved) async {
    setState(() => _busy = true);
    final error = await ref.read(approvalsViewModelProvider(widget.chatId).notifier).approve(widget.revision, approved: approved);
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) showStudioSnack(context, error);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final all = [for (final a in ref.watch(approvalsViewModelProvider(widget.chatId)).value ?? const <Approval>[]) if (a.revision == widget.revision) a];
    if (all.isEmpty) {
      if (!widget.canApprove) return const SizedBox.shrink();
      return StudioButton(
        label: 'Approve REV ${widget.revision}',
        icon: Icons.verified_outlined,
        dense: true,
        kind: BtnKind.ghost,
        busy: _busy,
        tooltip: 'Say that this version is final. Everyone with this chat sees it.',
        onPressed: _busy ? null : () => _set(true),
      );
    }
    final mine = all.any((a) => a.mine);
    return PopupMenuButton<bool>(
      tooltip: 'Who approved REV ${widget.revision}',
      enabled: !_busy,
      onSelected: _set,
      itemBuilder: (_) => [
        for (final a in all) PopupMenuItem(enabled: false, child: Text('${a.name} · ${_when(a.at)}', style: TextStyle(color: c.text2))),
        if (widget.canApprove) ...[
          const PopupMenuDivider(),
          PopupMenuItem(value: !mine, child: Text(mine ? 'Take back my approval' : 'Approve REV ${widget.revision} too')),
        ],
      ],
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(border: Border.all(color: c.success.withAlpha(140)), borderRadius: BorderRadius.circular(15)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.verified, size: 14, color: c.success),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 200),
            child: Text('Approved by ${all.first.name}${all.length > 1 ? ' +${all.length - 1}' : ''}', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.success)),
          ),
        ]),
      ),
    );
  }

  static String _when(DateTime at) {
    final t = at.toLocal();
    String two(int n) => '$n'.padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}';
  }
}
