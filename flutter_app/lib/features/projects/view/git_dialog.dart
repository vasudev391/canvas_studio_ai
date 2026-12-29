import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/monitoring/error_reporter.dart';
import '../../../core/network/api_client.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../../services/project_folder.dart';
import '../view_model/projects_view_model.dart';

/// Adds a project from a Git repository. null = cancelled.
Future<ReferenceProject?> showGitDialog(BuildContext context) =>
    showDialog<ReferenceProject>(context: context, barrierDismissible: false, builder: (_) => const _GitDialog());

class _GitDialog extends ConsumerStatefulWidget {
  const _GitDialog();
  @override
  ConsumerState<_GitDialog> createState() => _GitDialogState();
}

class _GitDialogState extends ConsumerState<_GitDialog> {
  final _url = TextEditingController(), _branch = TextEditingController(), _token = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    _url.dispose();
    _branch.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (busy) return;
    if (_url.text.trim().isEmpty) return setState(() => error = 'Enter the repository’s address.');
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final p = await ref.read(projectsViewModelProvider.notifier).connectGit(url: _url.text, branch: _branch.text, token: _token.text);
      if (mounted) Navigator.pop(context, p);
    } catch (e, st) {
      if (e is! FolderException && e is! ApiException) reportError(e, st);
      if (mounted) {
        setState(() {
          busy = false;
          error = e is ApiException ? e.message : '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return AlertDialog(
      title: const Text('Add a project from Git'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 6),
            TextField(controller: _url, autofocus: true, enabled: !busy, onSubmitted: (_) => _add(), decoration: const InputDecoration(labelText: 'Repository address', hintText: 'https://github.com/team/app.git')),
            const SizedBox(height: 12),
            TextField(controller: _branch, enabled: !busy, onSubmitted: (_) => _add(), decoration: const InputDecoration(labelText: 'Branch (optional)', hintText: 'main')),
            const SizedBox(height: 12),
            TextField(controller: _token, enabled: !busy, obscureText: true, onSubmitted: (_) => _add(), decoration: const InputDecoration(labelText: _tokenLabel)),
            const SizedBox(height: 8),
            Text('The token is used once and never saved.', style: TextStyle(fontSize: 12, color: c.text3)),
            if (error != null) ...[const SizedBox(height: 12), Text(error!, style: TextStyle(fontSize: 13, height: 1.4, color: c.warning))],
          ]),
        ),
      ),
      actions: [
        StudioButton(label: 'Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(context)),
        StudioButton(label: 'Add project', kind: BtnKind.primary, busy: busy, onPressed: busy ? null : _add),
      ],
    );
  }
}

const _tokenLabel = 'Access token (only for a private repository)';

/// For refreshing a private repository. null = cancelled.
Future<String?> askForToken(BuildContext context) {
  var token = '';
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('This repository is private'),
      content: SizedBox(
        width: 420,
        child: TextField(
          autofocus: true,
          obscureText: true,
          onChanged: (v) => token = v,
          onSubmitted: (v) => Navigator.pop(context, v),
          decoration: const InputDecoration(labelText: 'Access token', helperText: 'Used once and never saved.'),
        ),
      ),
      actions: [
        StudioButton(label: 'Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(context)),
        StudioButton(label: 'Refresh', kind: BtnKind.primary, onPressed: () => Navigator.pop(context, token)),
      ],
    ),
  );
}
