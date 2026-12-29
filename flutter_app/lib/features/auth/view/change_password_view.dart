import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../view_model/session_view_model.dart';

/// Hidden for the rest of this session once the person closes the banner; the
/// next person sees it again.
class _BannerClosed extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(sessionViewModelProvider.select((s) => s.user?.id));
    return false;
  }

  void close() => state = true;
}

final _bannerClosed = NotifierProvider<_BannerClosed, bool>(_BannerClosed.new);

/// Shown on every page until a default or reset password is changed.
class PasswordBanner extends ConsumerWidget {
  const PasswordBanner({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final must = !ref.watch(_bannerClosed) && ref.watch(sessionViewModelProvider.select((s) => s.user?.mustChangePassword ?? false));
    final c = StudioColors.of(context);
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      child: !must
          ? const SizedBox(width: double.infinity)
          : Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: c.warning.withAlpha(28),
              child: Row(children: [
                Expanded(
                  child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 6, children: [
                    Icon(Icons.key_outlined, size: 16, color: c.warning),
                    Text("Change your password — you're using the one you were given.", style: TextStyle(fontSize: 13, color: c.text)),
                    StudioButton(label: 'Change password', dense: true, onPressed: () => context.push(Routes.changePassword)),
                  ]),
                ),
                StudioIconButton(icon: Icons.close, tooltip: 'Remind me later', onPressed: ref.read(_bannerClosed.notifier).close),
              ]),
            ),
    );
  }
}

class ChangePasswordView extends ConsumerStatefulWidget {
  const ChangePasswordView({super.key});
  @override
  ConsumerState<ChangePasswordView> createState() => _ChangePasswordViewState();
}

class _ChangePasswordViewState extends ConsumerState<ChangePasswordView> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _again = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_next.text != _again.text) {
      setState(() => _error = "The new passwords don't match.");
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await ref.read(sessionViewModelProvider.notifier).changePassword(_current.text, _next.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
    if (err == null) {
      showStudioSnack(context, 'Password changed.');
      context.canPop() ? context.pop() : context.go(Routes.newChat);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Scaffold(
      backgroundColor: c.bg0,
      appBar: AppBar(backgroundColor: c.bg0, title: const Text('Change password', style: TextStyle(fontSize: 15))),
      body: PageBody(maxWidth: 420, children: [
        const PageHeading(kicker: 'Account', title: 'Choose a new password', description: 'At least 10 characters with a letter, a number and a symbol. You stay signed in on this device.'),
        const SizedBox(height: 24),
        TextField(controller: _current, obscureText: true, autofillHints: const [AutofillHints.password], decoration: const InputDecoration(labelText: 'Current password')),
        const SizedBox(height: 12),
        TextField(controller: _next, obscureText: true, autofillHints: const [AutofillHints.newPassword], decoration: const InputDecoration(labelText: 'New password')),
        const SizedBox(height: 12),
        TextField(controller: _again, obscureText: true, onSubmitted: (_) => _save(), decoration: const InputDecoration(labelText: 'New password again')),
        if (_error != null) ...[const SizedBox(height: 12), Text(_error!, style: TextStyle(color: c.accent))],
        const SizedBox(height: 20),
        Align(alignment: Alignment.centerLeft, child: StudioButton(label: 'Save password', kind: BtnKind.primary, busy: _busy, onPressed: _save)),
      ]),
    );
  }
}
