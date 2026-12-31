import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../../data/sources/llm_probe.dart';
import '../view_model/ai_model_view_model.dart';

/// Settings → AI model: every configured model server, which one is in use,
/// and quick test / edit / delete.
class AiModelsView extends ConsumerWidget {
  const AiModelsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final settings = ref.watch(aiModelsViewModelProvider);
    return PageBody(maxWidth: 960, children: [
      PageHeading(
        kicker: 'Settings · AI model',
        title: 'AI model providers',
        description: 'Point the Studio at your own self-hosted model: the NJ Qwen server, Ollama, LM Studio, llama.cpp, or any on-prem server with an OpenAI-compatible API. Gemini, Claude and OpenAI work too when a super admin allows them. A model you add is only for you, unless you’re an admin. The one in use makes your screens.',
        actions: [
          StudioButton(label: 'Back to settings', icon: Icons.arrow_back, kind: BtnKind.ghost, onPressed: () => context.go(Routes.settings)),
          StudioButton(label: 'Where to find the values', icon: Icons.help_outline, onPressed: () => context.go(Routes.aiModelHelp)),
          StudioButton(label: 'Add provider', icon: Icons.add, kind: BtnKind.primary, onPressed: () => context.go(Routes.aiModelEdit('new'))),
        ],
      ),
      const SizedBox(height: 24),
      settings.when(
        loading: () => const SkeletonLines(count: 4, height: 28),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(aiModelsViewModelProvider)),
        data: (s) => s.providers.isEmpty
            ? Panel(
                dashed: true,
                child: Column(children: [
                  Icon(Icons.memory, color: c.text2),
                  const SizedBox(height: 10),
                  const Text('No AI model set up yet', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text('Add your self-hosted server to start generating screens.', style: TextStyle(color: c.text3)),
                  const SizedBox(height: 14),
                  StudioButton(label: 'Add provider', kind: BtnKind.primary, onPressed: () => context.go(Routes.aiModelEdit('new'))),
                ]),
              )
            : Column(children: [for (final p in s.providers) _ProviderCard(provider: p, active: p.id == s.activeId)]),
      ),
      const SizedBox(height: 20),
      Text(
        'API keys are sent to the Studio server once and never shown again. Only the server talks to the model.',
        style: TextStyle(fontSize: 12, height: 1.5, color: c.text3),
      ),
    ]);
  }
}

class _ProviderCard extends ConsumerStatefulWidget {
  const _ProviderCard({required this.provider, required this.active});
  final LlmProvider provider;
  final bool active;
  @override
  ConsumerState<_ProviderCard> createState() => _ProviderCardState();
}

class _ProviderCardState extends ConsumerState<_ProviderCard> {
  bool testing = false;

  Future<void> _test() async {
    setState(() => testing = true);
    final r = await ref.read(aiModelsViewModelProvider.notifier).test(widget.provider);
    if (!mounted) return;
    setState(() => testing = false);
    showStudioSnack(context, r.message);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove “${widget.provider.name}”?'),
        content: const Text('Its address, key and settings will be deleted from the Studio server.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true) await ref.read(aiModelsViewModelProvider.notifier).delete(widget.provider.id);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final p = widget.provider;
    final t = p.lastTest;
    final (statusText, statusColor) = t == null
        ? ('Not tested', c.text3)
        : t.ok && (t.modelFound || t.models.isEmpty)
            ? ('Connected · ${t.latencyMs ?? '–'} ms', c.success)
            : t.ok
                ? ('Connected · model not found', c.warning)
                : ('Can’t connect', c.accent);
    final offNetwork = !p.kind.isOutside && !looksSelfHosted(p.baseUrl);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: widget.active ? c.accentTint : c.bg1,
          border: Border.all(color: widget.active ? c.accent.withAlpha(140) : c.line),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.memory, size: 18, color: widget.active ? c.accent : c.text2),
            const SizedBox(width: 10),
            Expanded(child: Text(p.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
            if (widget.active)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(3)),
                child: Text('IN USE', style: mono(context, size: 10, color: c.onAccent)),
              ),
          ]),
          const SizedBox(height: 8),
          Text('${p.kind.label} · ${p.model.isEmpty ? 'no model set' : p.model}', style: TextStyle(fontSize: 13, color: c.text2)),
          const SizedBox(height: 2),
          if (!p.kind.isOutside) Text(p.baseUrl, style: mono(context, size: 11, color: c.text3), overflow: TextOverflow.ellipsis),
          const SizedBox(height: 10),
          Wrap(spacing: 14, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            StatusText(statusText, statusColor),
            if (p.hasApiKey) Text('key saved', style: mono(context, size: 11, color: c.text3)),
            if (p.personal) Text('only you', style: mono(context, size: 11, color: c.text3)),
            if (!p.editable) Text('shared by your admin', style: mono(context, size: 11, color: c.text3)),
            if (p.vision) Text('vision', style: mono(context, size: 11, color: c.reference)),
            if (offNetwork) StatusText('check the address', c.warning),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (!widget.active) StudioButton(label: 'Use this model', dense: true, kind: BtnKind.primary, onPressed: () => ref.read(aiModelsViewModelProvider.notifier).setActive(p.id)),
            StudioButton(label: 'Test', icon: Icons.network_check, dense: true, busy: testing, onPressed: _test),
            if (p.editable) StudioButton(label: 'Edit', icon: Icons.edit_outlined, dense: true, onPressed: () => context.go(Routes.aiModelEdit(p.id))),
            if (p.editable) StudioButton(label: 'Remove', dense: true, kind: BtnKind.ghost, onPressed: _delete),
          ]),
        ]),
      ),
    );
  }
}
