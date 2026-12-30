import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../services/srs_check.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../view_model/workspace_view_model.dart';

/// What the files ask for, and whether it is in the screens. What is missing
/// can be asked for with one click, while these are still the newest screens.
class SrsReportCard extends ConsumerWidget {
  const SrsReportCard({super.key, required this.chatId, required this.report});
  final String chatId;
  final SrsReport report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final vm = ref.read(workspaceViewModelProvider(chatId).notifier);
    final free = !ref.watch(workspaceViewModelProvider(chatId).select((s) => s.generating));
    final newest = ref.watch(chatByIdProvider(chatId).select((x) => x?.current?.id)) == report.revision;
    final missing = report.missing;
    final small = TextStyle(fontSize: 12, height: 1.4, color: c.text3);
    void add(List<SrsItem> items) => vm.send(SrsReport.request(items), added: true);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        MonoLabel('Requirement check · REV ${report.revision}'),
        const SizedBox(height: 4),
        Text(report.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        for (final i in report.items) _row(c, i, small, newest && free ? () => add([i]) : null),
        if (newest && free && missing.length > 1) ...[
          const SizedBox(height: 8),
          StudioButton(label: 'Add all ${missing.length} missing', icon: Icons.playlist_add, dense: true, onPressed: () => add(missing)),
        ],
        if (!newest) ...[
          const SizedBox(height: 8),
          Text('The screens have changed since this check.', style: small),
          const SizedBox(height: 6),
          StudioButton(label: 'Check again', icon: Icons.fact_check_outlined, dense: true, onPressed: free ? vm.checkRequirements : null),
        ],
        const SizedBox(height: 8),
        if (report.notes.isNotEmpty) Text(report.notes, style: small),
        Text('The AI can be wrong. Look at the screens before you rely on this list.', style: small),
      ]),
    );
  }

  Widget _row(StudioColors c, SrsItem i, TextStyle small, VoidCallback? add) {
    final (icon, color, status) = switch (i.status) {
      SrsStatus.done => (Icons.check, c.success, ''),
      SrsStatus.missing => (Icons.close, c.accent, 'Missing'),
      SrsStatus.unsure => (Icons.question_mark, c.warning, 'Not sure, please look'),
      SrsStatus.notMade => (Icons.circle_outlined, c.text3, 'Screen not made yet'),
    };
    final where = [status, i.screen, i.file].where((s) => s.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 14, color: color)),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SelectableText(i.text, style: const TextStyle(height: 1.4)),
            if (where.isNotEmpty) Text(where, style: small),
          ]),
        ),
        if (i.status == SrsStatus.missing && add != null) ...[
          const SizedBox(width: 8),
          StudioButton(label: 'Add it', dense: true, onPressed: add),
        ],
      ]),
    );
  }
}
