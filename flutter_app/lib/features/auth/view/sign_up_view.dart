import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/dev_accounts.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../view_model/session_view_model.dart';

/// A new person asks for an account. An admin approves it before the first sign-in.
class SignUpView extends ConsumerStatefulWidget {
  const SignUpView({super.key});
  @override
  ConsumerState<SignUpView> createState() => _SignUpViewState();
}

class _SignUpViewState extends ConsumerState<SignUpView> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _department = TextEditingController();
  final _reason = TextEditingController();
  final _password = TextEditingController();
  final _again = TextEditingController();
  bool _busy = false;
  bool _sent = false;
  bool? _first; // the first account in the hosted test build: it is the admin
  String? _error;

  @override
  void dispose() {
    for (final t in [_name, _email, _department, _reason, _password, _again]) {
      t.dispose();
    }
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    if (_password.text != _again.text) return setState(() => _error = "The passwords don't match.");
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await ref.read(sessionViewModelProvider.notifier).signUp(name: _name.text, email: _email.text, password: _password.text, department: _department.text, reason: _reason.text);
    if (!mounted) return;
    if (err == null && _first == true) {
      // It is an active admin now: sign in, and the router opens the app.
      await ref.read(sessionViewModelProvider.notifier).signIn(email: _email.text, password: _password.text, asAdmin: false);
      if (!mounted) return;
    }
    setState(() {
      _busy = false;
      _error = err;
      _sent = err == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    _first ??= ref.watch(firstAccountFreeProvider).value; // kept as it was when the page opened
    final first = _first ?? false;
    final back = Align(
      alignment: Alignment.centerLeft,
      child: StudioButton(label: 'Back to sign in', icon: Icons.arrow_back, kind: BtnKind.ghost, onPressed: () => context.go(Routes.login)),
    );
    Widget field(TextEditingController t, String label, {bool secret = false, List<String>? hints, TextInputType? type, String? help, VoidCallback? onDone}) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
            controller: t,
            obscureText: secret,
            keyboardType: type,
            autofillHints: hints,
            textInputAction: onDone == null ? TextInputAction.next : TextInputAction.done,
            onSubmitted: onDone == null ? null : (_) => onDone(),
            decoration: InputDecoration(labelText: label, helperText: help, helperMaxLines: 2),
          ),
        );
    return Scaffold(
      backgroundColor: c.bg0,
      body: SafeArea(
        child: PageBody(
            maxWidth: 420,
            children: _sent
                ? [
                    DevAccounts.firstAccountAdminBuild
                        ? const PageHeading(
                            kicker: 'Account',
                            title: 'Account created',
                            description: 'If it is the first account in this browser, it is the admin and you can sign in now. Otherwise an admin approves it first.')
                        : PageHeading(kicker: 'Account', title: 'Request sent', description: '${_email.text.trim()} is waiting for an admin. You can sign in with your password once it is approved.'),
                    const SizedBox(height: 20),
                    back,
                  ]
                : [
                    if (first)
                      const PageHeading(
                          kicker: 'Account',
                          title: 'Create the admin account',
                          description: 'This is the first account in this browser, so it is the admin. Choose your own password: there is no preset one.')
                    else
                      const PageHeading(
                          kicker: 'Account',
                          title: 'Create an account',
                          description: DevAccounts.firstAccountAdminBuild
                              ? 'Accounts in this test build are kept in this browser. The first one made here is the admin.'
                              : 'An admin approves new accounts before the first sign-in.'),
                    const SizedBox(height: 24),
                    AutofillGroup(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        field(_name, 'Name', hints: const [AutofillHints.name]),
                        field(_email, 'Work email', hints: const [AutofillHints.username, AutofillHints.email], type: TextInputType.emailAddress),
                        field(_department, 'Department (optional)'),
                        field(_reason, 'Why do you need access? (optional)'),
                        field(_password, 'Password', secret: true, hints: const [AutofillHints.newPassword], help: 'At least 10 characters with a letter, a number and a symbol.'),
                        field(_again, 'Password again', secret: true, onDone: _send),
                      ]),
                    ),
                    if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: c.accent, fontSize: 13)))),
                    const SizedBox(height: 6),
                    SizedBox(height: 48, child: StudioButton(label: 'Create account', kind: BtnKind.primary, expand: true, busy: _busy, onPressed: _send)),
                    const SizedBox(height: 12),
                    back,
                  ]),
      ),
    );
  }
}
