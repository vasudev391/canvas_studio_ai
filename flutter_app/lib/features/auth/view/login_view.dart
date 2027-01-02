import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/dev_accounts.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../view_model/session_view_model.dart';

/// Email + password sign-in with User and Admin tabs.
class LoginView extends StatelessWidget {
  const LoginView({super.key});

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Scaffold(
      backgroundColor: c.bg0,
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 900;
        final form = _SignInPanel(padded: wide);
        if (!wide) {
          return SafeArea(child: Container(color: c.bg1, child: form));
        }
        return Row(children: [
          Expanded(
            child: DraftingGrid(
              child: Stack(children: [
                const Center(child: _TraceIllustration()),
                Positioned(
                  left: 48,
                  bottom: 40,
                  right: 48,
                  child: Text(
                    'New screens, traced over the project you already ship — its widgets, its colours, its conventions.',
                    style: TextStyle(fontSize: 15, height: 1.6, color: c.text2),
                  ),
                ),
              ]),
            ),
          ),
          Container(
            width: 480,
            decoration: BoxDecoration(color: c.bg1, border: Border(left: BorderSide(color: c.line))),
            child: form,
          ),
        ]);
      }),
    );
  }
}

class _SignInPanel extends ConsumerStatefulWidget {
  const _SignInPanel({required this.padded});
  final bool padded;
  @override
  ConsumerState<_SignInPanel> createState() => _SignInPanelState();
}

class _SignInPanelState extends ConsumerState<_SignInPanel> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this)..addListener(_tabChanged);
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _show = false;

  bool get _admin => _tabs.index == 1;
  int _tab = 0;

  /// The other tab starts empty: these are different accounts.
  void _tabChanged() {
    if (_tabs.index == _tab) return;
    _email.clear();
    _password.clear();
    ref.read(sessionViewModelProvider.notifier).forgetError();
    setState(() {
      _tab = _tabs.index;
      _show = false;
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    await ref.read(sessionViewModelProvider.notifier).signIn(email: _email.text, password: _password.text, asAdmin: _admin);
    if (!mounted || !ref.read(sessionViewModelProvider).signedIn) return;
    _email.clear();
    _password.clear();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionViewModelProvider);
    final canSignUp = ref.watch(signupOpenProvider).value ?? false; // until the server says so
    final first = ref.watch(firstAccountFreeProvider).value ?? false; // hosted test build, nobody here yet
    final local = ref.read(sessionViewModelProvider.notifier).isLocal;
    final c = StudioColors.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.padded ? 56 : 24, vertical: widget.padded ? 44 : 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Row(children: [
          StudioMark(size: 20),
          SizedBox(width: 10),
          Text('NJGroup AI UI Studio', style: TextStyle(fontWeight: FontWeight.w600)),
        ]),
        Expanded(
          child: Center(
            child: s.restoring
                ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent))
                : SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 380),
                      // No autofill: the browser would fill the boxes in for the next person.
                      child: first
                          ? const _FirstAccount()
                          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              const Text('Sign in to NJ Canvas AI', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w600, height: 1.2)),
                              const SizedBox(height: 20),
                              TabBar(
                                controller: _tabs,
                                labelColor: c.text,
                                unselectedLabelColor: c.text3,
                                indicatorColor: c.accent,
                                dividerColor: c.line,
                                tabs: const [Tab(text: 'User login'), Tab(text: 'Admin login')],
                              ),
                              const SizedBox(height: 20),
                              TextField(
                                controller: _email,
                                autofocus: true,
                                keyboardType: TextInputType.emailAddress,
                                textInputAction: TextInputAction.next,
                                autofillHints: null, // not the same as leaving it out: that turns it on
                                decoration: const InputDecoration(labelText: 'Work email'),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _password,
                                obscureText: !_show,
                                autofillHints: null,
                                onSubmitted: (_) => _go(),
                                decoration: InputDecoration(
                                  labelText: 'Password',
                                  suffixIcon: IconButton(
                                    tooltip: _show ? 'Hide password' : 'Show password',
                                    icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18),
                                    onPressed: () => setState(() => _show = !_show),
                                  ),
                                ),
                              ),
                              AnimatedSize(
                                duration: const Duration(milliseconds: 200),
                                child: !_admin
                                    ? const SizedBox(width: double.infinity)
                                    : Container(
                                        margin: const EdgeInsets.only(top: 14),
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(border: Border.all(color: c.reference.withAlpha(90)), borderRadius: BorderRadius.circular(6), color: c.reference.withAlpha(14)),
                                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                          Icon(Icons.shield_outlined, size: 16, color: c.reference),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text("Admin accounts only. You'll open the admin panel to approve people, set limits and see usage.",
                                                style: TextStyle(fontSize: 12, color: c.text2, height: 1.5)),
                                          ),
                                        ]),
                                      ),
                              ),
                              const SizedBox(height: 18),
                              SizedBox(
                                height: 48,
                                child: StudioButton(
                                  label: _admin ? 'Sign in to admin panel' : 'Sign in',
                                  kind: BtnKind.primary,
                                  expand: true,
                                  busy: s.busy,
                                  onPressed: _go,
                                ),
                              ),
                              AnimatedSize(
                                duration: const Duration(milliseconds: 200),
                                child: s.error == null
                                    ? const SizedBox(width: double.infinity)
                                    : Padding(
                                        padding: const EdgeInsets.only(top: 12),
                                        child: Semantics(liveRegion: true, child: Text(s.error!, style: TextStyle(color: c.accent, fontSize: 13))),
                                      ),
                              ),
                              const SizedBox(height: 24),
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(6)),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  const MonoLabel('New here?'),
                                  const SizedBox(height: 6),
                                  Text(
                                    local && DevAccounts.firstAccountAdminBuild
                                        ? 'Test build: accounts live in this browser. The first account you create here is the admin.'
                                        : local
                                            ? 'Demo mode: accounts live in this browser. Start the app with your dev_accounts.json to get the default admin and user.'
                                            : canSignUp
                                                ? 'Create an account and an admin will approve it, or ask an admin to add you.'
                                                : 'Ask an admin to add you.',
                                    style: TextStyle(fontSize: 12, color: c.text2, height: 1.5),
                                  ),
                                  if (canSignUp) ...[
                                    const SizedBox(height: 10),
                                    StudioButton(label: 'Create an account', dense: true, onPressed: () => context.go(Routes.signUp)),
                                  ],
                                ]),
                              ),
                            ]),
                    ),
                  ),
          ),
        ),
        Text(local ? 'Demo mode · 5 wrong tries locks for 15 min' : 'Server mode · 5 wrong tries locks for 15 min', style: mono(context, size: 11, color: c.text3)),
      ]),
    );
  }
}

/// The hosted test build in a browser with no account yet: there is no preset
/// password, so the way in is to create the admin account.
class _FirstAccount extends StatelessWidget {
  const _FirstAccount();
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Welcome to NJ Canvas AI', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w600, height: 1.2)),
      const SizedBox(height: 14),
      Text(
        'This browser has no account yet, and there is no preset password. Create the first account: it becomes the admin, and you are signed in straight away.',
        style: TextStyle(fontSize: 14, color: c.text2, height: 1.55),
      ),
      const SizedBox(height: 10),
      Text('Accounts and chats are kept in this browser only.', style: TextStyle(fontSize: 12, color: c.text3, height: 1.5)),
      const SizedBox(height: 22),
      SizedBox(
        height: 48,
        child: StudioButton(label: 'Create the admin account', kind: BtnKind.primary, expand: true, onPressed: () => context.go(Routes.signUp)),
      ),
    ]);
  }
}

/// Reference screen (blue) with a new screen traced over it (orange-red).
/// The new outline draws itself in once.
class _TraceIllustration extends StatelessWidget {
  const _TraceIllustration();
  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return ExcludeSemantics(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 1600),
        curve: Curves.easeInOutCubic,
        builder: (context, t, _) => CustomPaint(size: const Size(460, 520), painter: _TracePainter(t, c.reference, c.accent, c.text3)),
      ),
    );
  }
}

class _TracePainter extends CustomPainter {
  _TracePainter(this.t, this.ref, this.accent, this.label);
  final double t;
  final Color ref;
  final Color accent;
  final Color label;

  @override
  void paint(Canvas canvas, Size size) {
    final refPaint = Paint()
      ..color = ref.withAlpha(140)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final newPaint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    RRect r(double x, double y, double w, double h, double rad) => RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(rad));

    // Reference screen.
    for (final rr in [r(10, 20, 210, 460, 20), r(26, 56, 178, 90, 8), r(26, 160, 178, 120, 8), r(26, 420, 178, 34, 6)]) {
      canvas.drawRRect(rr, refPaint);
    }
    // New screen traced over it, drawn progressively.
    final shapes = [r(230, 50, 210, 460, 20), r(246, 86, 178, 90, 8), r(246, 190, 85, 120, 8), r(339, 190, 85, 120, 8), r(246, 450, 178, 34, 6)];
    final path = Path();
    for (final rr in shapes) {
      path.addRRect(rr);
    }
    for (final m in path.computeMetrics()) {
      canvas.drawPath(m.extractPath(0, m.length * t), newPaint);
    }
    final tp = TextPainter(textDirection: TextDirection.ltr);
    void label0(String s, Offset o, Color col) {
      tp.text = TextSpan(text: s, style: TextStyle(fontFamily: kMono, fontFamilyFallback: kMonoFallback, fontSize: 12, color: col));
      tp.layout();
      tp.paint(canvas, o);
    }

    label0('◆ reference', const Offset(10, 0), ref);
    label0('◇ traced · new screen', const Offset(230, 30), accent);
  }

  @override
  bool shouldRepaint(_TracePainter old) => old.t != t;
}
