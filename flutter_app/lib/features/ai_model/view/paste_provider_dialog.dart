import 'package:flutter/material.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../../services/provider_import.dart';
import '../view_model/ai_model_view_model.dart';

/// Reads pasted JSON or YAML into [base]: one model for the form, or all of
/// them to add. null = cancelled.
Future<List<LlmProvider>?> showPasteProviderDialog(BuildContext context, LlmProvider base) => showDialog<List<LlmProvider>>(context: context, builder: (_) => _PasteDialog(base));

class _PasteDialog extends StatefulWidget {
  const _PasteDialog(this.base);
  final LlmProvider base;
  @override
  State<_PasteDialog> createState() => _PasteDialogState();
}

class _PasteDialogState extends State<_PasteDialog> {
  final text = TextEditingController();
  String? error;
  List<LlmProvider> choices = const [];

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  void _read() {
    try {
      final found = readProviders(text.text, widget.base);
      if (found.length == 1) return Navigator.pop(context, found);
      setState(() {
        error = null;
        choices = found;
      });
    } on FormatException catch (e) {
      setState(() {
        error = e.message;
        choices = const [];
      });
    }
  }

  void _all() {
    for (final p in choices) {
      if (llmProblems(p).values.firstOrNull case final why?) return setState(() => error = '${p.name}: $why');
    }
    Navigator.pop(context, choices);
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return AlertDialog(
      title: const Text('Paste model settings'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 6),
            TextField(
              controller: text,
              autofocus: true,
              minLines: 9,
              maxLines: 16,
              enableSuggestions: false,
              autocorrect: false,
              style: mono(context, color: c.text),
              onChanged: (_) => choices.isEmpty ? null : setState(() => choices = const []),
              decoration: const InputDecoration(
                labelText: 'JSON or YAML',
                alignLabelWithHint: true,
                hintText: 'name: Company Qwen\nbase_url: http://10.0.0.5:8000/v1\nmodel: Qwen/Qwen4-35B\napi_key: only if your server needs one\ncontext_window: 32768\nvision: true',
              ),
            ),
            const SizedBox(height: 8),
            Text('This fills in the form and tests the connection. Nothing is saved until you press Save.', style: TextStyle(fontSize: 12, height: 1.4, color: c.text3)),
            if (error != null) ...[const SizedBox(height: 12), Text(error!, style: TextStyle(fontSize: 13, height: 1.4, color: c.warning))],
            if (choices.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('There are ${choices.length} models in this text. Add all of them, or choose one for the form:', style: const TextStyle(fontWeight: FontWeight.w500)),
              for (final p in choices)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(Icons.memory, size: 18, color: c.text2),
                  title: Text(p.name),
                  subtitle: Text('${p.model} · ${p.baseUrl}', overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.pop(context, [p]),
                ),
            ],
          ]),
        ),
      ),
      actions: [
        StudioButton(label: 'Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(context)),
        StudioButton(label: 'Fill and test', kind: choices.isEmpty ? BtnKind.primary : BtnKind.ghost, onPressed: _read),
        if (choices.isNotEmpty) StudioButton(label: 'Add all ${choices.length}', kind: BtnKind.primary, onPressed: _all),
      ],
    );
  }
}
