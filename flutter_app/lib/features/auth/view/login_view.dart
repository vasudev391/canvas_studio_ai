import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../view_model/session_view_model.dart';

/// NJGroup SSO sign-in. Company accounts only, no public sign-up.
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

class _SignInPanelState extends ConsumerState<_SignInPanel> {
  final _name = TextEditingController();
  final _email = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  void _go() => ref.read(sessionViewModelProvider.notifier).signIn(name: _name.text, email: _email.text);

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(sessionViewModelProvider);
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
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Text(local ? 'Welcome to the Studio' : 'Sign in with your NJGroup account', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600, height: 1.2)),
                        const SizedBox(height: 16),
                        Text(
                          local
                              ? 'Local mode: your chats, projects and model settings stay on this device, and the app talks to your own model server.'
                              : 'Studio is for NJGroup employees only. Your projects, chats and prototypes stay under your account.',
                          style: TextStyle(color: c.text2, height: 1.6),
                        ),
                        const SizedBox(height: 24),
                        if (local) ...[
                          TextField(controller: _name, autofocus: true, textInputAction: TextInputAction.next, decoration: const InputDecoration(labelText: 'Your name')),
                          const SizedBox(height: 12),
                          TextField(controller: _email, keyboardType: TextInputType.emailAddress, onSubmitted: (_) => _go(), decoration: const InputDecoration(labelText: 'Work email (optional)')),
                          const SizedBox(height: 20),
                        ],
                        SizedBox(
                          height: 48,
                          child: StudioButton(
                            label: local ? 'Continue' : (s.busy ? 'Opening NJGroup SSO…' : 'Continue with NJGroup SSO'),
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
                              : Padding(padding: const EdgeInsets.only(top: 12), child: Text(s.error!, style: TextStyle(color: c.accent, fontSize: 12))),
                        ),
                        if (!local) ...[
                          const SizedBox(height: 24),
                          Text('Only company accounts can sign in. Personal email and public sign-up are not available.', style: TextStyle(fontSize: 12, color: c.text2, height: 1.5)),
                        ],
                      ]),
                    ),
                  ),
          ),
        ),
        Text(local ? 'Local mode · Web · Windows · macOS · Linux · Android · iOS' : 'Server mode · Web · Windows · macOS · Linux · Android · iOS', style: mono(context, size: 11, color: c.text3)),
      ]),
    );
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
      tp.text = TextSpan(text: s, style: TextStyle(fontFamily: kMono, fontFamilyFallback: kMonoFallback, fontSize: 11, color: col));
      tp.layout();
      tp.paint(canvas, o);
    }

    label0('◆ reference', const Offset(10, 0), ref);
    label0('◇ traced · new screen', const Offset(230, 30), accent);
  }

  @override
  bool shouldRepaint(_TracePainter old) => old.t != t;
}
