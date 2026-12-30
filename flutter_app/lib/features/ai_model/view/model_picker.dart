import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../view_model/ai_model_view_model.dart';

/// The model in use, shown in the chat composer and on the welcome screen.
/// Its menu switches provider, switches model on the same server, tests
/// the connection, and opens the settings — without leaving the chat.
class ModelPickerChip extends ConsumerStatefulWidget {
  const ModelPickerChip({super.key});
  @override
  ConsumerState<ModelPickerChip> createState() => _ModelPickerChipState();
}

class _ModelPickerChipState extends ConsumerState<ModelPickerChip> {
  bool testing = false;

  Future<void> _onSelected(String v, LlmSettings s) async {
    final vm = ref.read(aiModelsViewModelProvider.notifier);
    final active = s.active;
    if (v.startsWith('use:')) {
      await vm.setActive(v.substring(4));
    } else if (v.startsWith('model:') && active != null) {
      await vm.save(active.copyWith(model: v.substring(6)));
      if (mounted) showStudioSnack(context, 'Now using ${v.substring(6)}');
    } else if (v == 'test' && active != null) {
      setState(() => testing = true);
      final r = await vm.test(active);
      if (!mounted) return;
      setState(() => testing = false);
      showStudioSnack(context, r.message);
    } else if (v == 'edit' && active != null) {
      context.go(Routes.aiModelEdit(active.id));
    } else if (v == 'add') {
      context.go(Routes.aiModelEdit('new'));
    } else if (v == 'manage') {
      context.go(Routes.aiModels);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final settings = ref.watch(aiModelsViewModelProvider);
    final s = settings.value;
    final active = s?.active;
    final t = active?.lastTest;
    final dot = active == null
        ? c.warning
        : t == null
            ? c.text3
            : t.ok && (t.modelFound || t.models.isEmpty)
                ? c.success
                : c.accent;
    final label = active == null ? 'Set up AI model' : (active.model.isEmpty ? active.name : active.model);

    return PopupMenuButton<String>(
      tooltip: active == null ? 'No AI model yet' : '${active.name} · ${active.baseUrl}',
      enabled: s != null,
      onSelected: (v) => _onSelected(v, s!),
      itemBuilder: (_) => [
        if (s != null && s.providers.isNotEmpty) ...[
          const PopupMenuItem(enabled: false, height: 28, child: MonoLabel('Providers')),
          for (final p in s.providers)
            PopupMenuItem(
              value: 'use:${p.id}',
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: p.kind.isOutside ? 6 : 0), // three lines
              child: Row(children: [
                Icon(p.id == s.activeId ? Icons.radio_button_checked : Icons.radio_button_off, size: 16, color: p.id == s.activeId ? c.accent : c.lineStrong),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(p.name, overflow: TextOverflow.ellipsis),
                    Text('${p.model.isEmpty ? 'no model set' : p.model}${p.personal ? ' · only you' : ''}', overflow: TextOverflow.ellipsis, style: mono(context, size: 11, color: c.text3)),
                    if (p.kind.isOutside) Text('outside the company', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: c.warning)),
                  ]),
                ),
              ]),
            ),
        ],
        if (active != null && active.editable && (active.lastTest?.models.length ?? 0) > 1) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(enabled: false, height: 28, child: MonoLabel('Models on this server')),
          for (final m in active.lastTest!.models.take(12))
            PopupMenuItem(
              value: 'model:$m',
              child: Row(children: [
                Icon(m == active.model ? Icons.check : Icons.memory, size: 16, color: m == active.model ? c.accent : c.text3),
                const SizedBox(width: 10),
                Expanded(child: Text(m, overflow: TextOverflow.ellipsis, style: mono(context, color: c.text))),
              ]),
            ),
        ],
        const PopupMenuDivider(),
        if (active != null) ...[
          const PopupMenuItem(value: 'test', child: Row(children: [Icon(Icons.network_check, size: 16), SizedBox(width: 10), Flexible(child: Text('Test connection', overflow: TextOverflow.ellipsis))])),
          if (active.editable) const PopupMenuItem(value: 'edit', child: Row(children: [Icon(Icons.tune, size: 16), SizedBox(width: 10), Flexible(child: Text('Configure this model…', overflow: TextOverflow.ellipsis))])),
        ],
        const PopupMenuItem(value: 'add', child: Row(children: [Icon(Icons.add, size: 16), SizedBox(width: 10), Flexible(child: Text('Add a model server…', overflow: TextOverflow.ellipsis))])),
        const PopupMenuItem(value: 'manage', child: Row(children: [Icon(Icons.list, size: 16), SizedBox(width: 10), Flexible(child: Text('Manage all models', overflow: TextOverflow.ellipsis))])),
      ],
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(border: Border.all(color: active == null ? c.warning.withAlpha(160) : c.line), borderRadius: BorderRadius.circular(15)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (testing)
            SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: c.accent))
          else
            Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Icon(Icons.memory, size: 14, color: c.text2),
          const SizedBox(width: 4),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 180),
              child: Text(label, overflow: TextOverflow.ellipsis, style: mono(context, size: 11, color: active == null ? c.warning : c.text)),
            ),
          ),
          Icon(Icons.expand_more, size: 16, color: c.text3),
        ]),
      ),
    );
  }
}
