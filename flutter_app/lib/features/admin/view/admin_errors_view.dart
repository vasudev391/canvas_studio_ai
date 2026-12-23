import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../view_model/admin_view_model.dart';
import 'admin_widgets.dart';

/// Errors from the app, the server and the AI model. One row per bug, with
/// how often it happened and how many people it hit.
class AdminErrorsView extends ConsumerStatefulWidget {
  const AdminErrorsView({super.key});
  @override
  ConsumerState<AdminErrorsView> createState() => _AdminErrorsViewState();
}

class _AdminErrorsViewState extends ConsumerState<AdminErrorsView> {
  bool _fixed = false;
  late final Timer _refresh;

  @override
  void initState() {
    super.initState();
    // Stays current while it is open on a second screen.
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) => ref.invalidate(adminErrorsProvider));
  }

  @override
  void dispose() {
    _refresh.cancel();
    super.dispose();
  }

  Future<void> _copyReport() => runAction(context, () async {
        final (text, err) = await ref.read(adminActionsProvider).errorReport();
        if (text != null) await Clipboard.setData(ClipboardData(text: text));
        return err;
      }, done: 'Report copied. Paste it into a bug ticket or an AI assistant.');

  @override
  Widget build(BuildContext context) {
    final demo = ref.watch(adminIsDemoProvider);
    return PageBody(children: [
      const PageHeading(kicker: 'Errors', title: 'What went wrong', description: 'Each bug is listed once and counted. Personal details are removed before saving.'),
      const SizedBox(height: 16),
      if (demo)
        const EmptyNote('Errors are collected in server mode. In this demo they only appear in the browser console.')
      else ...[
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final fixed in [false, true])
            ChoiceChip(label: Text(fixed ? 'Fixed' : 'Open'), selected: _fixed == fixed, showCheckmark: false, onSelected: (_) => setState(() => _fixed = fixed)),
          StudioButton(label: 'Refresh', icon: Icons.refresh, dense: true, onPressed: () => ref.invalidate(adminErrorsProvider)),
          StudioButton(label: 'Copy report', icon: Icons.copy_outlined, dense: true, tooltip: 'All open errors as text', onPressed: _copyReport),
        ]),
        const SizedBox(height: 14),
        AsyncBody(
          value: ref.watch(adminErrorsProvider(_fixed)),
          onRetry: () => ref.invalidate(adminErrorsProvider),
          data: (rows) => rows.isEmpty
              ? EmptyNote(_fixed ? 'Nothing has been marked fixed yet.' : 'No open errors.')
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final e in rows) _ErrorTile(e, key: ValueKey(e.id))]),
        ),
      ],
    ]);
  }
}

class _ErrorTile extends ConsumerWidget {
  const _ErrorTile(this.error, {super.key});
  final AppError error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final e = error;
    final small = mono(context, size: 12, color: c.text3);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: c.bg1,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: c.line)),
        child: ExpansionTile(
          shape: const Border(),
          title: Text('${e.kind}: ${e.message}', maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(spacing: 14, runSpacing: 4, children: [
              Text(e.sourceLabel, style: small.copyWith(color: c.text2)),
              Text('${e.count}×', style: small.copyWith(color: c.text2)),
              Text('${e.users} ${e.users == 1 ? 'person' : 'people'}', style: small),
              Text(timeAgo(e.lastSeen), style: small),
              if (e.place.isNotEmpty) Text(e.place, style: small, overflow: TextOverflow.ellipsis),
              if (e.cameBack) Text('Came back after a fix', style: small.copyWith(color: c.warning)),
            ]),
          ),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(e.message),
            if (e.stack.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                constraints: const BoxConstraints(maxHeight: 320),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: c.bg0, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
                child: SingleChildScrollView(child: SelectableText(e.stack, style: mono(context, size: 12, color: c.text2))),
              ),
            ],
            const SizedBox(height: 12),
            Text('Ref ${e.ref} · first seen ${timeAgo(e.firstSeen)}${e.client.isEmpty ? '' : ' · ${e.client}'}', style: small),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: StudioButton(
                label: e.fixed ? 'Reopen' : 'Mark fixed',
                icon: e.fixed ? Icons.undo : Icons.check,
                dense: true,
                tooltip: e.fixed ? null : 'It reopens by itself if it happens again',
                onPressed: () => runAction(context, () => ref.read(adminActionsProvider).setErrorFixed(e.id, !e.fixed)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
