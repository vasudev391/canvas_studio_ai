import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';

typedef _Row = ({String box, String where, String? page});

/// Where to find what one way of connecting asks for.
class _Way {
  const _Way(this.title, this.intro, this.rows, {this.note});
  final String title;
  final String intro;
  final List<_Row> rows;
  final String? note;
}

const _company = _Way(
  'Company Qwen server',
  'Ask IT, or the person who started the model server, for the address and the key.',
  [
    (box: 'Server type', where: 'vLLM for most company servers. Not sure? Choose Custom on-prem server.', page: null),
    (box: 'Base URL', where: 'The address of the server with its port, usually ending in /v1. Example: http://10.0.0.5:8000/v1', page: null),
    (box: 'API key', where: 'Only if the server asks for one. For vLLM it is the value after --api-key in its start command.', page: null),
    (box: 'Model name', where: 'Press Test connection: the box becomes a list of the names on the server. Choose one.', page: null),
    (box: 'Max output tokens · Context window', where: 'Ask for the server’s limits. The context window is the value after --max-model-len in its start command.', page: null),
  ],
);

const _geminiKey = _Way(
  'Google Gemini with an API key',
  'The easiest way. You need a Google account that may use Google AI Studio.',
  [
    (box: 'API key', where: 'Open Google AI Studio, press Create API key, choose a project and copy the whole key. A new key can take a minute to work.', page: 'https://aistudio.google.com/api-keys'),
    (box: 'Model', where: 'Nothing to look up: once the key is in, the list fills with the models of your key. Choose one, then press Test connection. If it says that your plan does not include the model, choose another: a free key usually has the Flash models, not the biggest ones.', page: null),
  ],
  note: 'A Gemini app subscription gives no API key. Paid use needs billing on the project of the key.',
);

const _geminiFile = _Way(
  'Gemini with a Google Cloud file',
  'For a company that has Gemini in Google Cloud. Often only the Google Cloud admin can do this.',
  [
    (box: 'Vertex AI API', where: 'Choose your project at the top of this page, then press Enable. The project needs billing.', page: 'https://console.cloud.google.com/apis/library/aiplatform.googleapis.com'),
    (box: 'Service account file', where: 'Create a service account with the role roles/aiplatform.user. Open it, then Keys → Add key → Create new key → JSON. The file downloads once, so keep it safe.', page: 'https://console.cloud.google.com/iam-admin/serviceaccounts'),
    (box: 'Region', where: 'Leave it at global, unless your company wants one region, such as asia-south1 (Mumbai).', page: null),
    (box: 'Model', where: 'The list fills by itself once the file is chosen.', page: null),
  ],
);

const _geminiSignIn = _Way(
  'Gemini with the Google sign-in',
  'For admins. Press Sign in with Google: Google’s page opens on the computer that runs the Studio, and that computer stays signed in.',
  [
    (box: 'gcloud', where: 'Google’s own tool must be on the computer that runs the Studio.', page: 'https://cloud.google.com/sdk/docs/install'),
    (box: 'Project ID', where: 'After the sign-in, tap your project. Or copy its ID from this list: the ID, not the name.', page: 'https://console.cloud.google.com/cloud-resource-manager'),
    (box: 'Vertex AI API', where: 'It must be turned on in that project, and the project needs billing.', page: 'https://console.cloud.google.com/apis/library/aiplatform.googleapis.com'),
    (box: 'Your roles', where: 'Your Google account needs roles/aiplatform.user and roles/serviceusage.serviceUsageConsumer in the project. Ask the Google Cloud admin.', page: null),
    (box: 'Region', where: 'Leave it at global, unless your company wants one region.', page: null),
  ],
);

const _claude = _Way(
  'Anthropic Claude',
  'You need a Claude Console account with credit. A Claude chat subscription alone gives no key.',
  [
    (box: 'API key', where: 'Open the Claude Console, press Create key and copy it. It is shown only once.', page: 'https://platform.claude.com/settings/keys'),
    (box: 'Model', where: 'Once the key is in, the list fills with the models of your key. Choose one.', page: null),
  ],
);

const _openAi = _Way(
  'OpenAI (Codex)',
  'You need an OpenAI Platform account with credit. A ChatGPT subscription gives no key.',
  [
    (box: 'API key', where: 'Open the OpenAI Platform, press Create new secret key and copy it. It is shown only once.', page: 'https://platform.openai.com/api-keys'),
    (box: 'Model', where: 'Once the key is in, the list fills with the models of your key. Choose one.', page: null),
  ],
);

_Way _for(LlmProvider p) => switch (p.kind) {
      LlmKind.gemini => _geminiKey,
      LlmKind.geminiCloud => p.googlePcSignIn ? _geminiSignIn : _geminiFile,
      LlmKind.claude => _claude,
      LlmKind.openAiCloud => _openAi,
      _ => _company,
    };

/// Over the form, so nothing typed is lost.
Future<void> showModelHelp(BuildContext context, LlmProvider p) => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_for(p).title),
        content: SizedBox(width: 560, child: SingleChildScrollView(child: _WayBody(_for(p)))),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
      ),
    );

/// Settings → AI model → Where to find the values.
class AiModelHelpView extends StatelessWidget {
  const AiModelHelpView({super.key});

  @override
  Widget build(BuildContext context) => PageBody(maxWidth: 860, children: [
        PageHeading(
          kicker: 'Settings · AI model',
          title: 'Where to find the values',
          description: 'What to type in each box, and where to get it. Never send a key or a key file in a chat or an e-mail.',
          actions: [
            StudioButton(label: 'Back to models', icon: Icons.arrow_back, kind: BtnKind.ghost, onPressed: () => context.go(Routes.aiModels)),
            StudioButton(label: 'Add provider', icon: Icons.add, kind: BtnKind.primary, onPressed: () => context.go(Routes.aiModelEdit('new'))),
          ],
        ),
        const SizedBox(height: 20),
        for (final w in [_company, _geminiKey, _geminiFile, _geminiSignIn, _claude, _openAi]) ...[Panel(title: w.title, child: _WayBody(w)), const SizedBox(height: 16)],
        Text('Gemini, Claude and OpenAI show up in the form after a super admin allows them in Admin → Settings.', style: TextStyle(fontSize: 12, height: 1.5, color: StudioColors.of(context).text3)),
      ]);
}

class _WayBody extends StatelessWidget {
  const _WayBody(this.way);
  final _Way way;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final small = TextStyle(fontSize: 13, height: 1.5, color: c.text2);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(way.intro, style: small),
      for (final r in way.rows) ...[
        const SizedBox(height: 14),
        Text(r.box, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(r.where, style: small),
        if (r.page case final page?)
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
            TextButton.icon(
              style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: c.reference),
              onPressed: () => launchUrl(Uri.parse(page)),
              icon: const Icon(Icons.open_in_new, size: 14),
              label: Text(page.replaceFirst('https://', ''), style: mono(context, size: 11, color: c.reference)),
            ),
          ]),
      ],
      if (way.note case final note?) ...[const SizedBox(height: 14), Text(note, style: small.copyWith(color: c.text3))],
    ]);
  }
}
