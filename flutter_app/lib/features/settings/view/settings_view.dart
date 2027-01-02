import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';

import '../../../core/di/providers.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../services/attention.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../auth/view_model/session_view_model.dart';
import '../../workspace/view_model/workspace_view_model.dart';
import '../view_model/settings_view_model.dart';

/// Account & profile (from the company directory), appearance, generation.
class SettingsView extends ConsumerWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final user = ref.watch(sessionViewModelProvider).user;
    final s = ref.watch(settingsViewModelProvider);
    final vm = ref.read(settingsViewModelProvider.notifier);
    final preview = ref.watch(previewSettingsProvider);
    final config = ref.watch(appConfigProvider);
    final llm = ref.watch(activeLlmProvider);
    final llmCount = ref.watch(aiModelsViewModelProvider).value?.providers.length ?? 0;

    Widget row(String label, Widget control, {bool last = false}) => Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: c.line.withAlpha(140)))),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(color: c.text2))),
            const SizedBox(width: 12),
            Flexible(child: Align(alignment: Alignment.centerRight, child: control)),
          ]),
        );

    final account = Panel(
      title: 'Account & profile',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Initials(user?.initials ?? '', size: 56),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(user?.name ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              Text(user?.email ?? '', style: mono(context)),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        if (!config.localMode) row('Department', Text(user?.department ?? '')),
        row('Role', Text(user?.role.label ?? '')),
        row('Signed in with', Text(config.localMode ? 'Local mode (this device)' : 'Email and password', style: TextStyle(color: c.reference)), last: true),
        const SizedBox(height: 8),
        Text(
          config.localMode
              ? 'Local mode keeps your chats, projects and model settings in this browser or app. Logging out keeps them; clearing browser data removes them.'
              : 'Ask an admin to change your name, email, department or role.',
          style: TextStyle(fontSize: 12, height: 1.5, color: c.text3),
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: StudioButton(label: 'Log out', icon: Icons.logout, kind: BtnKind.danger, onPressed: ref.read(sessionViewModelProvider.notifier).signOut),
        ),
      ]),
    );

    final appearance = Panel(
      title: 'Appearance',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          // (choice, label, background, side bar, body); all solid colours.
          for (final (i, (look, label, bg, bar, body)) in const [
            (Appearance.dark, 'Dark', Color(0xFF14171B), Color(0x5AE8E4DA), Color(0x28E8E4DA)),
            (Appearance.light, 'Light', Color(0xFFF2F0EA), Color(0x5A1C1F24), Color(0x281C1F24)),
            (Appearance.system, 'System', Color(0xFF5A6068), Color(0x5AE8E4DA), Color(0x28E8E4DA)),
            (Appearance.nj, 'NJ Theme', StudioColors.njWhite, StudioColors.njBlue, Color(0xFFF6F6F6)),
          ].indexed) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(
              child: Semantics(
                button: true,
                selected: s.appearance == look,
                label: look == Appearance.nj ? label : '$label theme',
                child: InkWell(
                  onTap: () => vm.setAppearance(look),
                  borderRadius: BorderRadius.circular(6),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(border: Border.all(color: s.appearance == look ? c.accent : c.line), borderRadius: BorderRadius.circular(6)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(
                        height: 44,
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(4),
                          border: look == Appearance.nj ? Border.all(color: const Color(0xFFDEE2E6)) : null,
                        ),
                        child: Row(children: [
                          Container(width: 12, color: bar),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Container(
                              color: body,
                              alignment: Alignment.topLeft,
                              // NJ Theme's third colour: the logo red.
                              child: look == Appearance.nj ? Container(width: 14, height: 4, margin: const EdgeInsets.all(4), color: StudioColors.njRed) : null,
                            ),
                          ),
                        ]),
                      ),
                      const SizedBox(height: 6),
                      Text(label, style: const TextStyle(fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                ),
              ),
            ),
          ],
        ]),
      ]),
    );

    final aiModel = Panel(
      title: 'AI model',
      trailing: StudioButton(label: 'Manage', dense: true, onPressed: () => context.go(Routes.aiModels)),
      child: llm == null
          ? Row(children: [
              Icon(Icons.warning_amber_rounded, size: 18, color: c.warning),
              const SizedBox(width: 8),
              Expanded(child: Text('No model set up. Generation won’t work until you add one.', style: TextStyle(color: c.warning, fontSize: 12))),
            ])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              row('In use', Text(llm.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500))),
              row('Model', Text(llm.model.isEmpty ? 'not set' : llm.model, overflow: TextOverflow.ellipsis, style: mono(context, color: llm.model.isEmpty ? c.warning : c.text))),
              row('Server', Text(llm.baseUrl, overflow: TextOverflow.ellipsis, style: mono(context, size: 11))),
              row('Providers configured', Text('$llmCount'), last: true),
            ]),
    );

    final generation = Panel(
      title: 'Generation',
      child: Column(children: [
        row(
          'Default preview',
          DropdownButton<PreviewDevice>(
            value: preview.device,
            isDense: true,
            underline: const SizedBox.shrink(),
            dropdownColor: c.bg2,
            items: [for (final d in PreviewDevice.values) DropdownMenuItem(value: d, child: Text(d.label))],
            onChanged: (d) => d == null ? null : ref.read(previewSettingsProvider.notifier).setDevice(d),
          ),
        ),
        row(
          'Code language in the Code tab',
          DropdownButton<CodeLanguage>(
            key: const Key('code-language'),
            value: s.codeLanguage,
            isDense: true,
            underline: const SizedBox.shrink(),
            dropdownColor: c.bg2,
            items: [for (final l in CodeLanguage.values) DropdownMenuItem(value: l, child: Text(l.label))],
            onChanged: (l) => l == null ? null : vm.setCodeLanguage(l),
          ),
        ),
        row('Ask before creating a new widget', Switch(value: s.askBeforeNewWidget, onChanged: (_) => vm.toggleAskBeforeNewWidget())),
        row('Reuse existing widgets', Text('always · set by project', style: mono(context, color: c.reference))),
        row('Data', Text(config.localMode ? 'On this device · model called directly' : 'Studio server ${config.apiBaseUrl}', overflow: TextOverflow.ellipsis, style: mono(context, color: c.text2)), last: true),
      ]),
    );

    final attention = ref.read(attentionProvider);
    final permission = attention.permission;
    final noNotice = switch (permission) {
      NoticePermission.blocked => 'Notifications are blocked in this browser. Allow them in the browser’s settings for this site.',
      NoticePermission.impossible => 'Browser notifications don’t work at this address: they need https, or the app on this computer.',
      _ => null,
    };
    final done = Panel(
      title: 'When the AI is done',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        row(
          'Browser notification, when I’m in another tab or app',
          Switch(
            key: const Key('browser-notice'),
            value: s.browserNotice && permission != NoticePermission.impossible,
            onChanged: permission == NoticePermission.impossible
                ? null
                : (on) async {
                    if (on && attention.permission == NoticePermission.notAsked) await attention.ask();
                    vm.setBrowserNotice(on);
                  },
          ),
        ),
        row('Sound', Switch(key: const Key('sound'), value: s.sound, onChanged: vm.setSound), last: true),
        if (noNotice != null) Text(noNotice, style: TextStyle(fontSize: 12, height: 1.5, color: c.text3)),
      ]),
    );

    return PageBody(maxWidth: 1100, children: [
      const PageHeading(kicker: 'Settings', title: 'Settings & profile'),
      const SizedBox(height: 22),
      LayoutBuilder(builder: (context, box) {
        if (box.maxWidth < 820) return Column(children: [aiModel, const SizedBox(height: 16), account, const SizedBox(height: 16), appearance, const SizedBox(height: 16), done, const SizedBox(height: 16), generation]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: account),
          const SizedBox(width: 20),
          Expanded(child: Column(children: [aiModel, const SizedBox(height: 20), appearance, const SizedBox(height: 20), done, const SizedBox(height: 20), generation])),
        ]);
      }),
    ]);
  }
}
