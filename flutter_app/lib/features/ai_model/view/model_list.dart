import 'package:flutter/material.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../view_model/ai_model_view_model.dart';

/// Every model the key in the form gives, to tap. A long list can be searched.
class ModelList extends StatefulWidget {
  const ModelList({super.key, required this.state, required this.onPick, required this.onRetry});
  final LlmEditorState state;
  final ValueChanged<String> onPick;
  final VoidCallback onRetry;
  @override
  State<ModelList> createState() => _ModelListState();
}

class _ModelListState extends State<ModelList> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final s = widget.state;
    final small = TextStyle(fontSize: 12, height: 1.4, color: c.text3);
    if (s.listing) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(children: [
          SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
          const SizedBox(width: 10),
          Expanded(child: Text('Loading the models of this key…', style: small)),
        ]),
      );
    }
    if (s.noModels case final why?) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.error_outline, size: 16, color: c.accent),
            const SizedBox(width: 8),
            Expanded(child: SelectableText(why, style: small.copyWith(color: c.text))),
          ]),
          const SizedBox(height: 8),
          StudioButton(label: 'Try again', icon: Icons.refresh, dense: true, onPressed: widget.onRetry),
        ]),
      );
    }
    if (s.models.isEmpty) return const SizedBox.shrink();
    final chosen = s.draft.modelNames;
    final many = s.models.length > 12;
    final shown = [for (final m in s.models) if (!many || m.toLowerCase().contains(_search.trim().toLowerCase())) m];
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const MonoLabel('Models you can use · tap the ones you want'),
        const SizedBox(height: 8),
        if (many) ...[
          TextField(onChanged: (v) => setState(() => _search = v), decoration: InputDecoration(labelText: 'Search ${s.models.length} models', prefixIcon: const Icon(Icons.search, size: 18))),
          const SizedBox(height: 8),
        ],
        if (shown.isEmpty) Text('No model has “${_search.trim()}” in its name.', style: small),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220),
          child: SingleChildScrollView(
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final m in shown)
                ChoiceChip(
                  label: Text(m, style: mono(context, size: 11, color: chosen.contains(m) ? c.text : c.text2)),
                  selected: chosen.contains(m),
                  onSelected: (_) => widget.onPick(m),
                  showCheckmark: false,
                  selectedColor: c.accentTint,
                  backgroundColor: Colors.transparent,
                  side: BorderSide(color: chosen.contains(m) ? c.accent : c.line),
                ),
            ]),
          ),
        ),
      ]),
    );
  }
}
