import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart' show ApiException;
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../view_model/ai_model_view_model.dart';

/// Signs the computer that runs the Studio in to Google Cloud, then offers its
/// projects.
class GoogleSignInPanel extends ConsumerWidget {
  const GoogleSignInPanel({super.key, required this.project, required this.onProject});
  final String project;
  final ValueChanged<String> onProject;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final vm = ref.read(googleSignInProvider.notifier);
    final small = TextStyle(fontSize: 12, height: 1.4, color: c.text3);
    final again = StudioButton(label: 'Check again', icon: Icons.refresh, dense: true, onPressed: vm.refresh);

    Future<void> signIn() async {
      try {
        await vm.signIn();
      } on ApiException catch (e) {
        if (context.mounted) showStudioSnack(context, e.message);
      }
    }

    return ref.watch(googleSignInProvider).when(
          skipLoadingOnReload: true,
          loading: () => Row(children: [
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
            const SizedBox(width: 10),
            Expanded(child: Text('Looking for the Google sign-in…', style: small)),
          ]),
          error: (e, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(e is ApiException ? e.message : '$e', style: small.copyWith(color: c.accent)), const SizedBox(height: 8), again]),
          data: (s) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (!s.installed) ...[
              Text('Google’s tool (gcloud) isn’t installed on the computer that runs the Studio. Install it from cloud.google.com/sdk/docs/install and start the Studio again, or use an API key.', style: small.copyWith(color: c.text)),
              const SizedBox(height: 8),
              again,
            ] else
              Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                StudioButton(label: s.signedIn || s.busy ? 'Sign in again' : 'Sign in with Google', icon: Icons.login, kind: s.signedIn ? BtnKind.ghost : BtnKind.primary, onPressed: signIn),
                Text(
                  s.busy ? 'Finish on Google’s page. It opened on the computer that runs the Studio.' : s.signedIn ? 'Signed in on the computer that runs the Studio' : 'Google’s page opens on the computer that runs the Studio.',
                  style: small,
                ),
              ]),
            if (s.error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: SelectableText(s.error, style: small.copyWith(color: c.accent))),
            if (s.installed && s.signedIn && !s.busy && s.projects.isEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: again),
            if (s.projects.isNotEmpty) ...[
              const SizedBox(height: 14),
              const MonoLabel('Your projects · tap the one with Gemini'),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: SingleChildScrollView(
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final p in s.projects)
                      ChoiceChip(
                        label: Text(p.name, style: TextStyle(fontSize: 12, color: p.id == project ? c.text : c.text2)),
                        tooltip: p.id,
                        selected: p.id == project,
                        onSelected: (_) => onProject(p.id),
                        showCheckmark: false,
                        selectedColor: c.accentTint,
                        backgroundColor: Colors.transparent,
                        side: BorderSide(color: p.id == project ? c.accent : c.line),
                      ),
                  ]),
                ),
              ),
            ],
          ]),
        );
  }
}
