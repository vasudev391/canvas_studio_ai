import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/monitoring/error_reporter.dart';
import '../../../data/models/models.dart';

class SessionState {
  const SessionState({this.user, this.busy = false, this.restoring = false, this.error, this.openAdmin = false});
  final UserProfile? user;
  final bool busy;
  final bool restoring; // checking for a saved sign-in at start-up
  final String? error;

  /// Signed in from the Admin login tab: open the admin panel first.
  final bool openAdmin;
  bool get signedIn => user != null;
  bool get isAdmin => user?.isAdmin ?? false;
}

/// Who is signed in. The router watches this to guard every page.
class SessionViewModel extends Notifier<SessionState> {
  @override
  SessionState build() {
    // A refused token refresh in server mode ends the session.
    ref.read(apiClientProvider).onSignedOut = () {
      if (ref.mounted) state = const SessionState(error: 'Your session has ended. Sign in again.');
    };
    Future.microtask(_restore);
    return const SessionState(restoring: true);
  }

  bool get isLocal => ref.read(authRepositoryProvider).isLocal;

  Future<void> _restore() async {
    try {
      final user = await ref.read(authRepositoryProvider).restore();
      // A sign-in that started meanwhile wins over the saved session.
      if (ref.mounted && state.restoring) state = SessionState(user: user);
    } catch (_) {
      if (ref.mounted && state.restoring) state = const SessionState();
    }
  }

  /// [asAdmin]: the Admin login tab. Errors are shown under the form.
  Future<void> signIn({required String email, required String password, bool asAdmin = false}) async {
    if (state.busy) return;
    if (email.trim().isEmpty || password.isEmpty) {
      state = const SessionState(error: 'Enter your email and password.');
      return;
    }
    state = const SessionState(busy: true);
    try {
      final user = await ref.read(authRepositoryProvider).signIn(email: email, password: password, asAdmin: asAdmin);
      if (ref.mounted) state = SessionState(user: user, openAdmin: asAdmin);
    } catch (e, st) {
      reportError(e, st);
      if (ref.mounted) state = SessionState(error: _message(e));
    }
  }

  /// Returns an error message, or null when the password was changed.
  Future<String?> changePassword(String current, String next) async {
    try {
      await ref.read(authRepositoryProvider).changePassword(current, next);
      final user = state.user;
      if (user != null && ref.mounted) state = SessionState(user: user.copyWith(mustChangePassword: false), openAdmin: state.openAdmin);
      return null;
    } catch (e, st) {
      reportError(e, st);
      return _message(e);
    }
  }

  Future<void> signOut() async {
    await ref.read(authRepositoryProvider).signOut();
    if (ref.mounted) state = const SessionState();
  }

  String _message(Object e) {
    final s = e.toString();
    return s.replaceFirst(RegExp(r' \(\d{3}\)$'), '');
  }
}

final sessionViewModelProvider = NotifierProvider<SessionViewModel, SessionState>(SessionViewModel.new);

/// The signed-in person's usage meter. Refreshed after each generation.
final myUsageProvider = FutureProvider.autoDispose<UsageSummary?>((ref) async {
  final signedIn = ref.watch(sessionViewModelProvider.select((s) => s.signedIn));
  if (!signedIn) return null;
  return ref.read(authRepositoryProvider).myUsage();
});
