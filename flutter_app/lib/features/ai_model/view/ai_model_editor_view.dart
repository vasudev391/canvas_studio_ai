import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_client.dart' show ApiException;
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../../data/sources/llm_probe.dart';
import '../view_model/ai_model_view_model.dart';
import 'paste_provider_dialog.dart';

/// Add or edit one AI model provider. [providerId] is an id or 'new'.
class AiModelEditorView extends ConsumerWidget {
  const AiModelEditorView({super.key, required this.providerId});
  final String providerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(aiModelsViewModelProvider);
    // Wait for the list so an existing provider opens with its values.
    return list.when(
      loading: () => const Padding(padding: EdgeInsets.all(40), child: SkeletonLines(count: 6, height: 24)),
      error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(aiModelsViewModelProvider)),
      data: (s) => providerId != 'new' && s.providers.every((p) => p.id != providerId)
          ? Center(child: StudioButton(label: 'This provider no longer exists — back', onPressed: () => context.go(Routes.aiModels)))
          : _Editor(providerId: providerId),
    );
  }
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor({required this.providerId});
  final String providerId;
  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final LlmEditorViewModel vm = ref.read(llmEditorViewModelProvider(widget.providerId).notifier);
  late final LlmProvider initial = ref.read(llmEditorViewModelProvider(widget.providerId)).draft;

  late final name = TextEditingController(text: initial.name);
  late final baseUrl = TextEditingController(text: initial.baseUrl);
  late final model = TextEditingController(text: initial.model);
  final apiKey = TextEditingController();
  late final chatPath = TextEditingController(text: initial.chatPath);
  late final modelsPath = TextEditingController(text: initial.modelsPath);
  late final authHeader = TextEditingController(text: initial.authHeader);
  late final authPrefix = TextEditingController(text: initial.authPrefix);
  late final List<(TextEditingController, TextEditingController)> headers = [
    for (final e in initial.extraHeaders.entries) (TextEditingController(text: e.key), TextEditingController(text: e.value)),
  ];
  bool showKey = false;

  @override
  void dispose() {
    for (final c in [name, baseUrl, model, apiKey, chatPath, modelsPath, authHeader, authPrefix]) {
      c.dispose();
    }
    for (final (k, v) in headers) {
      k.dispose();
      v.dispose();
    }
    super.dispose();
  }

  void _syncHeaders() => vm.edit((p) => p.copyWith(extraHeaders: {
        for (final (k, v) in headers)
          if (k.text.trim().isNotEmpty) k.text.trim(): v.text,
      }));

  /// Keeps a text field in step when the ViewModel changes a value itself
  /// (switching server type, picking a model from the test result).
  void _sync(TextEditingController c, String v) {
    if (c.text != v) c.value = TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length));
  }

  int pasted = 0; // the number fields start again with the pasted values

  Future<void> _paste() async {
    final p = await showPasteProviderDialog(context, ref.read(llmEditorViewModelProvider(widget.providerId)).draft);
    if (p == null || !mounted) return;
    for (final (ctrl, v) in [(apiKey, p.apiKey ?? ''), (chatPath, p.chatPath), (modelsPath, p.modelsPath), (authHeader, p.authHeader), (authPrefix, p.authPrefix)]) {
      _sync(ctrl, v);
    }
    final old = [...headers];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final (k, v) in old) {
        k.dispose();
        v.dispose();
      }
    });
    setState(() {
      pasted++;
      headers
        ..clear()
        ..addAll([for (final e in p.extraHeaders.entries) (TextEditingController(text: e.key), TextEditingController(text: e.value))]);
    });
    await vm.fill(p);
  }

  Future<void> _save({bool use = false}) async {
    final bool ok;
    try {
      ok = await vm.save(makeActive: use);
    } on ApiException catch (e) {
      if (mounted) showStudioSnack(context, e.message);
      return;
    }
    if (!mounted) return;
    if (ok) {
      showStudioSnack(context, use ? 'Saved — this model is now in use' : 'Saved');
      context.go(Routes.aiModels);
    } else {
      showStudioSnack(context, 'Fix the highlighted fields');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final st = ref.watch(llmEditorViewModelProvider(widget.providerId));
    final d = st.draft;
    final err = st.showErrors ? st.errors : const <String, String>{};
    ref.listen(llmEditorViewModelProvider(widget.providerId).select((s) => s.draft), (_, n) {
      _sync(name, n.name);
      _sync(baseUrl, n.baseUrl);
      _sync(model, n.model);
    });

    final kindPicker = Panel(
      title: 'Server type',
      child: Wrap(spacing: 8, runSpacing: 8, children: [
        for (final k in LlmKind.values)
          ChoiceChip(
            label: Text(k.label, style: TextStyle(fontSize: 12, color: d.kind == k ? c.text : c.text2)),
            selected: d.kind == k,
            onSelected: (_) => vm.setKind(k),
            showCheckmark: false,
            selectedColor: c.accentTint,
            backgroundColor: Colors.transparent,
            side: BorderSide(color: d.kind == k ? c.accent : c.line),
            shape: const StadiumBorder(),
          ),
      ]),
    );

    final connection = Panel(
      title: 'Connection',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: name, onChanged: (v) => vm.edit((p) => p.copyWith(name: v)), decoration: InputDecoration(labelText: 'Display name', errorText: err['name'])),
        const SizedBox(height: 14),
        TextField(
          controller: baseUrl,
          onChanged: (v) => vm.edit((p) => p.copyWith(baseUrl: v.trim())),
          keyboardType: TextInputType.url,
          style: mono(context, color: c.text),
          decoration: InputDecoration(
            labelText: 'Base URL',
            hintText: 'http://10.0.0.5:8000/v1',
            helperText: 'The OpenAI-compatible root, usually ending in /v1',
            errorText: err['baseUrl'],
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          child: looksSelfHosted(d.baseUrl)
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.warning_amber_rounded, size: 16, color: c.warning),
                    const SizedBox(width: 8),
                    Expanded(child: Text('This doesn’t look like this computer or the company network. Only on-premises models can be used, so an outside address is refused.', style: TextStyle(fontSize: 12, height: 1.4, color: c.warning))),
                  ]),
                ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: apiKey,
          obscureText: !showKey,
          enableSuggestions: false,
          autocorrect: false,
          onChanged: (v) => vm.edit((p) => p.copyWith(apiKey: v.isEmpty ? null : v)),
          style: mono(context, color: c.text),
          decoration: InputDecoration(
            labelText: 'API key',
            hintText: d.hasApiKey ? '•••••••• saved — type to replace' : (d.kind.needsKeyByDefault ? 'If your server needs one' : 'Usually not needed'),
            suffixIcon: IconButton(
              tooltip: showKey ? 'Hide key' : 'Show key',
              icon: Icon(showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
              onPressed: () => setState(() => showKey = !showKey),
            ),
          ),
        ),
        if (d.hasApiKey && d.apiKey == null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: () => vm.edit((p) => p.copyWith(apiKey: '')), child: Text('Remove saved key', style: TextStyle(fontSize: 12, color: c.text3))),
          ),
        const SizedBox(height: 14),
        TextField(
          controller: model,
          onChanged: (v) => vm.edit((p) => p.copyWith(model: v.trim())),
          style: mono(context, color: c.text),
          decoration: InputDecoration(labelText: 'Model name', hintText: 'e.g. Qwen/Qwen3.8-27B-Instruct', errorText: err['model']),
        ),
        const SizedBox(height: 14),
        Row(children: [
          StudioButton(label: 'Test connection', icon: Icons.network_check, busy: st.testing, onPressed: vm.test),
          const SizedBox(width: 12),
          if (!st.testing && st.test == null) Expanded(child: Text('Checks the address, the key, and that the model answers.', style: TextStyle(fontSize: 12, color: c.text3))),
        ]),
        AnimatedSwitcher(duration: const Duration(milliseconds: 200), child: st.test == null ? const SizedBox.shrink() : _TestResult(key: ValueKey(st.test!.at), result: st.test!, current: d.model, onPick: (m) => vm.edit((p) => p.copyWith(model: m)))),
      ]),
    );

    final advanced = Panel(
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: ValueKey('adv-${d.kind == LlmKind.openAiCompatible}'),
          initiallyExpanded: d.kind == LlmKind.openAiCompatible,
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(top: 6),
          title: const Text('Custom on-prem server', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          subtitle: Text('Paths, auth header and extra headers for your own server or company gateway', style: TextStyle(fontSize: 12, color: c.text3)),
          children: [
            Row(children: [
              Expanded(child: TextField(controller: chatPath, style: mono(context, color: c.text), onChanged: (v) => vm.edit((p) => p.copyWith(chatPath: v.trim())), decoration: const InputDecoration(labelText: 'Chat path', hintText: '/chat/completions'))),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: modelsPath, style: mono(context, color: c.text), onChanged: (v) => vm.edit((p) => p.copyWith(modelsPath: v.trim())), decoration: const InputDecoration(labelText: 'Models path (for test)', hintText: '/models'))),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              Expanded(child: TextField(controller: authHeader, style: mono(context, color: c.text), onChanged: (v) => vm.edit((p) => p.copyWith(authHeader: v.trim())), decoration: const InputDecoration(labelText: 'Auth header', hintText: 'Authorization or X-API-Key'))),
              const SizedBox(width: 12),
              Expanded(child: TextField(controller: authPrefix, style: mono(context, color: c.text), onChanged: (v) => vm.edit((p) => p.copyWith(authPrefix: v)), decoration: const InputDecoration(labelText: 'Key prefix', hintText: '“Bearer ” or empty'))),
            ]),
            const SizedBox(height: 16),
            const Align(alignment: Alignment.centerLeft, child: MonoLabel('Extra headers · sent with every request')),
            const SizedBox(height: 8),
            for (var i = 0; i < headers.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(children: [
                  Expanded(child: TextField(controller: headers[i].$1, style: mono(context, color: c.text), onChanged: (_) => _syncHeaders(), decoration: const InputDecoration(hintText: 'Header'))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: headers[i].$2, style: mono(context, color: c.text), onChanged: (_) => _syncHeaders(), decoration: const InputDecoration(hintText: 'Value'))),
                  StudioIconButton(
                    icon: Icons.close,
                    tooltip: 'Remove header',
                    size: 32,
                    onPressed: () {
                      final (k, v) = headers.removeAt(i);
                      k.dispose();
                      v.dispose();
                      setState(() {});
                      _syncHeaders();
                    },
                  ),
                ]),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: StudioButton(label: 'Add header', icon: Icons.add, dense: true, kind: BtnKind.ghost, onPressed: () => setState(() => headers.add((TextEditingController(), TextEditingController())))),
            ),
          ],
        ),
      ),
    );

    final generation = Panel(
      title: 'Generation',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Temp(label: 'Clarifying questions', value: d.tempQuestions, onChanged: (v) => vm.edit((p) => p.copyWith(tempQuestions: v))),
        _Temp(label: 'HTML prototype', value: d.tempHtml, onChanged: (v) => vm.edit((p) => p.copyWith(tempHtml: v))),
        _Temp(label: 'HTML → Flutter code', value: d.tempFlutter, onChanged: (v) => vm.edit((p) => p.copyWith(tempFlutter: v))),
        Text('Lower = more predictable. Keep code generation low.', style: TextStyle(fontSize: 12, color: c.text3)),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: Text('Reasoning effort', style: TextStyle(color: c.text2))),
          Segmented<ReasoningEffort>(values: ReasoningEffort.values, selected: d.reasoning, label: (r) => r.name[0].toUpperCase() + r.name.substring(1), onChanged: (r) => vm.edit((p) => p.copyWith(reasoning: r))),
        ]),
        const SizedBox(height: 16),
        Wrap(key: ValueKey('numbers-$pasted'), spacing: 12, runSpacing: 14, children: [
          _NumField(label: 'Max output tokens', value: d.maxOutputTokens, error: err['maxOutputTokens'], onChanged: (v) => vm.edit((p) => p.copyWith(maxOutputTokens: v))),
          _NumField(label: 'Context window', value: d.contextWindow, error: err['contextWindow'], onChanged: (v) => vm.edit((p) => p.copyWith(contextWindow: v))),
          _NumField(label: 'Timeout (seconds)', value: d.timeoutSeconds, onChanged: (v) => vm.edit((p) => p.copyWith(timeoutSeconds: v))),
          _NumField(label: 'Requests at once', value: d.maxParallel, onChanged: (v) => vm.edit((p) => p.copyWith(maxParallel: v))),
        ]),
      ]),
    );

    final capabilities = Panel(
      title: 'What this model can do',
      child: Column(children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: d.vision,
          onChanged: (v) => vm.edit((p) => p.copyWith(vision: v)),
          title: const Text('Reads images (vision)'),
          subtitle: Text('Needed for Screenshot → UI', style: TextStyle(fontSize: 12, color: c.text3)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: d.jsonMode,
          onChanged: (v) => vm.edit((p) => p.copyWith(jsonMode: v)),
          title: const Text('JSON mode'),
          subtitle: Text('Ask for structured answers (questions, screen lists)', style: TextStyle(fontSize: 12, color: c.text3)),
        ),
      ]),
    );

    return Column(children: [
      Expanded(
        child: PageBody(maxWidth: 1100, children: [
          PageHeading(
            kicker: 'Settings · AI model',
            title: d.isNew ? 'Add a model provider' : 'Edit ${d.name.isEmpty ? 'provider' : d.name}',
            description: 'Works with any self-hosted server that speaks the OpenAI-compatible API.',
          ),
          const SizedBox(height: 14),
          Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            StudioButton(label: 'Paste JSON or YAML', icon: Icons.content_paste, onPressed: _paste),
            Text('Have the settings as text? Paste them, or fill in the form below. You do this once; they stay saved.', style: TextStyle(fontSize: 12, color: c.text3)),
          ]),
          const SizedBox(height: 20),
          LayoutBuilder(builder: (context, box) {
            final left = Column(children: [kindPicker, const SizedBox(height: 16), connection, const SizedBox(height: 16), advanced]);
            final right = Column(children: [generation, const SizedBox(height: 16), capabilities]);
            if (box.maxWidth < 860) return Column(children: [left, const SizedBox(height: 16), right]);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 11, child: left), const SizedBox(width: 20), Expanded(flex: 9, child: right)]);
          }),
        ]),
      ),
      // Sticky action bar.
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(color: c.bg1, border: Border(top: BorderSide(color: c.line))),
        child: SafeArea(
          top: false,
          child: Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
            StudioButton(label: 'Cancel', kind: BtnKind.ghost, onPressed: () => context.go(Routes.aiModels)),
            StudioButton(label: 'Save', busy: st.saving, onPressed: () => _save()),
            StudioButton(label: 'Save & use', kind: BtnKind.primary, busy: st.saving, onPressed: () => _save(use: true)),
          ]),
        ),
      ),
    ]);
  }
}

class _TestResult extends StatelessWidget {
  const _TestResult({super.key, required this.result, required this.current, required this.onPick});
  final LlmTestResult result;
  final String current;
  final ValueChanged<String> onPick;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final col = !result.ok ? c.accent : (result.modelFound ? c.success : c.warning);
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: col.withAlpha(150)), borderRadius: BorderRadius.circular(6)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(result.ok ? Icons.check_circle_outline : Icons.error_outline, size: 18, color: col),
          const SizedBox(width: 8),
          Expanded(child: Text(result.message, style: TextStyle(fontSize: 12, height: 1.4, color: c.text))),
        ]),
        if (result.models.isNotEmpty) ...[
          const SizedBox(height: 10),
          const MonoLabel('Models on this server · tap to use'),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final m in result.models.take(20))
              ChoiceChip(
                label: Text(m, style: mono(context, size: 11, color: m == current ? c.text : c.text2)),
                selected: m == current,
                onSelected: (_) => onPick(m),
                showCheckmark: false,
                selectedColor: c.accentTint,
                backgroundColor: Colors.transparent,
                side: BorderSide(color: m == current ? c.accent : c.line),
              ),
          ]),
        ],
      ]),
    );
  }
}

class _Temp extends StatelessWidget {
  const _Temp({required this.label, required this.value, required this.onChanged});
  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Row(children: [
      SizedBox(width: 160, child: Text(label, style: TextStyle(fontSize: 13, color: c.text2))),
      Expanded(
        child: Slider(
          value: value.clamp(0, 1).toDouble(),
          max: 1,
          divisions: 20,
          label: value.toStringAsFixed(2),
          activeColor: c.accent,
          inactiveColor: c.line,
          semanticFormatterCallback: (v) => '$label temperature ${v.toStringAsFixed(2)}',
          onChanged: onChanged,
        ),
      ),
      SizedBox(width: 40, child: Text(value.toStringAsFixed(2), textAlign: TextAlign.right, style: mono(context, color: c.text))),
    ]);
  }
}

class _NumField extends StatefulWidget {
  const _NumField({required this.label, required this.value, required this.onChanged, this.error});
  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  final String? error;
  @override
  State<_NumField> createState() => _NumFieldState();
}

class _NumFieldState extends State<_NumField> {
  late final ctrl = TextEditingController(text: '${widget.value}');
  @override
  void dispose() {
    ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 170,
        child: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: mono(context, color: StudioColors.of(context).text),
          onChanged: (v) => widget.onChanged(int.tryParse(v) ?? 0),
          decoration: InputDecoration(labelText: widget.label, errorText: widget.error, errorMaxLines: 2),
        ),
      );
}
