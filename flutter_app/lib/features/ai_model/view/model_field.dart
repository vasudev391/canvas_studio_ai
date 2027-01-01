import 'package:flutter/material.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../view_model/ai_model_view_model.dart';

/// The model of the form: a dropdown with what the key really gives, empty
/// until there is one. A company server whose list isn't known yet, or a name
/// that isn't in the list, is typed.
class ModelField extends StatefulWidget {
  const ModelField({super.key, required this.state, required this.vm, required this.typed, this.error});
  final LlmEditorState state;
  final LlmEditorViewModel vm;
  final TextEditingController typed;
  final String? error;
  @override
  State<ModelField> createState() => _ModelFieldState();
}

class _ModelFieldState extends State<ModelField> {
  bool _typing = false;
  bool _adding = false; // one more dropdown is open for another model

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final s = widget.state;
    final d = s.draft;
    final outside = d.kind.isOutside;
    final names = d.modelNames;
    final small = TextStyle(fontSize: 12, height: 1.4, color: c.text3);
    final several = names.length > 1 ? 'Saves ${names.length} models with the same ${d.kind == LlmKind.geminiCloud ? 'sign-in' : 'key'}. The first one is tested.' : null;
    Widget link(String label, VoidCallback onPressed) => TextButton(onPressed: onPressed, child: Text(label, style: TextStyle(fontSize: 12, color: c.text2)));

    if (_typing || !outside && s.models.isEmpty) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          controller: widget.typed,
          onChanged: (v) => widget.vm.edit((p) => p.copyWith(model: v)),
          style: mono(context, color: c.text),
          decoration: InputDecoration(labelText: 'Model name', helperMaxLines: 2, helperText: several ?? 'Several? Put a comma between them.', hintText: outside ? null : 'e.g. Qwen/Qwen3.8-27B-Instruct', errorText: widget.error),
        ),
        if (_typing) link('Choose from the list', () => setState(() => _typing = false)),
        if (s.noModels case final why?) _why(c, small, why),
      ]);
    }

    final left = [for (final m in s.models) if (!names.contains(m)) m];
    final rows = _adding || names.isEmpty ? [...names, ''] : names;
    final n = s.models.length;
    final help = s.listing
        ? 'Loading the models of this key…'
        : several ??
            (n > 0
                ? '$n ${n == 1 ? 'model' : 'models'} ${outside ? 'for this key' : 'on this server'}. Open the list, or type to search it.'
                : s.noModels != null || s.canList
                    ? null
                    : '${switch (d.kind) {
                        LlmKind.geminiCloud when d.googlePcSignIn => 'Sign in and pick the project',
                        LlmKind.geminiCloud => 'Choose the service account file',
                        _ => 'Enter the API key',
                      }} first. Its models then show up here.');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (i, name) in rows.indexed)
        Padding(
          padding: EdgeInsets.only(bottom: i < rows.length - 1 ? 10 : 0),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: _Choice(
                name: name,
                // A saved model may be missing in the list; it is still the chosen one.
                names: [if (name.isNotEmpty && !s.models.contains(name)) name, for (final m in s.models) if (m == name || !names.contains(m)) m],
                loading: s.listing,
                help: i == rows.length - 1 ? help : null,
                error: i == 0 ? widget.error : null,
                onChosen: (m) {
                  setState(() => _adding = false);
                  widget.vm.choose(i, m);
                },
              ),
            ),
            if (rows.length > 1)
              Padding(
                padding: const EdgeInsets.only(left: 6, top: 4),
                child: StudioIconButton(
                  icon: Icons.close,
                  tooltip: name.isEmpty ? 'Add no other' : 'Take $name out',
                  size: 36,
                  onPressed: () => name.isEmpty ? setState(() => _adding = false) : widget.vm.takeOut(name),
                ),
              ),
          ]),
        ),
      if (s.noModels case final why?) _why(c, small, why),
      Wrap(children: [
        if (!_adding && names.isNotEmpty && left.isNotEmpty) link('Add another model', () => setState(() => _adding = true)),
        link('Type the name instead', () => setState(() => _typing = true)),
      ]),
    ]);
  }

  Widget _why(StudioColors c, TextStyle small, String why) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.error_outline, size: 16, color: c.accent),
            const SizedBox(width: 8),
            Expanded(child: SelectableText(why, style: small.copyWith(color: c.text))),
          ]),
          const SizedBox(height: 8),
          StudioButton(label: 'Try again', icon: Icons.refresh, dense: true, onPressed: widget.vm.listModels),
        ]),
      );
}

/// One dropdown. Letters typed in it only search the list.
class _Choice extends StatefulWidget {
  const _Choice({required this.name, required this.names, required this.loading, required this.onChosen, this.help, this.error});
  final String name; // empty: nothing is chosen yet
  final List<String> names;
  final bool loading;
  final String? help;
  final String? error;
  final ValueChanged<String> onChosen;
  @override
  State<_Choice> createState() => _ChoiceState();
}

class _ChoiceState extends State<_Choice> {
  late final _text = TextEditingController(text: widget.name);

  @override
  void didUpdateWidget(_Choice old) {
    super.didUpdateWidget(old);
    // The dropdown itself keeps showing one that is no longer chosen.
    if (old.name != widget.name) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _text.text = widget.name : null);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final dropdown = DropdownMenu<String>(
      controller: _text,
      requestFocusOnTap: true, // not a focus node of our own: one that begins disabled could never be typed in
      enabled: widget.names.isNotEmpty,
      initialSelection: widget.name.isEmpty ? null : widget.name,
      enableFilter: true,
      expandedInsets: EdgeInsets.zero,
      menuHeight: 320,
      label: const Text('Model'),
      hintText: 'Type to search',
      helperText: widget.error == null ? widget.help : null,
      errorText: widget.error,
      textStyle: mono(context, color: c.text),
      inputDecorationTheme: Theme.of(context).inputDecorationTheme.copyWith(helperMaxLines: 3, errorMaxLines: 3),
      menuStyle: MenuStyle(backgroundColor: WidgetStatePropertyAll(c.bg2)),
      trailingIcon: widget.loading ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)) : null,
      dropdownMenuEntries: [for (final m in widget.names) DropdownMenuEntry(value: m, label: m, style: MenuItemButton.styleFrom(textStyle: mono(context, size: 12)))],
      onSelected: (m) => m == null ? _text.text = widget.name : widget.onChosen(m),
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (on) => !on && _text.text != widget.name ? _text.text = widget.name : null,
      child: dropdown,
    );
  }
}
