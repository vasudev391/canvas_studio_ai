import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../auth/view_model/session_view_model.dart';
import '../view_model/admin_view_model.dart';
import 'admin_widgets.dart';

/// Adds a person who can sign in at once, then shows the password if one was made.
Future<void> showAddUser(BuildContext context) async {
  final added = await showDialog<({String email, String? password})>(context: context, builder: (_) => const _AddUserDialog());
  if (added == null || !context.mounted) return;
  final password = added.password;
  if (password == null) return showStudioSnack(context, '${added.email} can sign in now.');
  await showOneTimePassword(context, password);
}

class _AddUserDialog extends ConsumerStatefulWidget {
  const _AddUserDialog();
  @override
  ConsumerState<_AddUserDialog> createState() => _AddUserDialogState();
}

class _AddUserDialogState extends ConsumerState<_AddUserDialog> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _department = TextEditingController();
  final _password = TextEditingController();
  Role _role = Role.user;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final t in [_name, _email, _department, _password]) {
      t.dispose();
    }
    super.dispose();
  }

  Future<void> _add() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final (password, err) = await ref
        .read(adminActionsProvider)
        .addUser(name: _name.text, email: _email.text, department: _department.text, role: _role, password: _password.text);
    if (!mounted) return;
    if (err == null) return Navigator.pop(context, (email: _email.text.trim(), password: password));
    setState(() {
      _busy = false;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final canAddAdmins = ref.watch(sessionViewModelProvider.select((s) => s.user?.isSuperAdmin ?? false));
    return AlertDialog(
      title: const Text('Add user'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 6), // room for the first label
            TextField(controller: _name, autofocus: true, textInputAction: TextInputAction.next, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: 12),
            TextField(controller: _email, keyboardType: TextInputType.emailAddress, textInputAction: TextInputAction.next, decoration: const InputDecoration(labelText: 'Work email')),
            const SizedBox(height: 12),
            TextField(controller: _department, textInputAction: TextInputAction.next, decoration: const InputDecoration(labelText: 'Department (optional)')),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => _add(),
              decoration: const InputDecoration(
                labelText: 'First password (optional)',
                helperText: 'At least 10 characters with a letter, a number and a symbol. Leave it empty and one is made for you.',
                helperMaxLines: 3,
              ),
            ),
            if (canAddAdmins) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<Role>(
                initialValue: _role,
                decoration: const InputDecoration(labelText: 'Role'),
                items: [for (final r in Role.values) DropdownMenuItem(value: r, child: Text(r.label))],
                onChanged: (r) => setState(() => _role = r ?? _role),
              ),
            ],
            if (_error != null)
              Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: c.accent, fontSize: 13)))),
          ]),
        ),
      ),
      actions: [
        StudioButton(label: 'Cancel', kind: BtnKind.ghost, onPressed: () => Navigator.pop(context)),
        StudioButton(label: 'Add', kind: BtnKind.primary, busy: _busy, onPressed: _add),
      ],
    );
  }
}
