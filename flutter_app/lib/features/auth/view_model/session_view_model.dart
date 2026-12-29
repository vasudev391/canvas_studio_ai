import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/monitoring/error_reporter.dart';
import '../../../data/models/models.dart';
import 'account_data.dart';

class SessionState {
  const SessionState({this.user, this.busy = false, this.restoring = false, this.error, this.openAdmin = false, this.someoneLeft = false, this.ends});
  final UserProfile? user;
  final bool busy;
  final bool restoring; // checking for a saved sign-in at start-up
  final String? error;

  /// Signed in from the Admin login tab: open the admin panel first.
  final bool openAdmin;

  /// Somebody signed out in this tab. The next person starts on their own
  /// first page, not on the last page of the one who left.
  final bool someoneLeft;

  /// When this sign-in ends by itself. The app watches the clock for it.
  final DateTime? ends;
  bool get signedIn => user != null;
  bool get isAdmin => user?.isAdmin ?? false;
}

/// Who is signed in. The router watches this to guard every page.
class SessionViewModel extends Notifier<SessionState> {
  @override
  SessionState build() {
    // A refused token refresh in server mode ends the session.
    ref.read(apiClientProvider).onSignedOut = () {
      if (ref.mounted) _leave(error: _ended);
    };
    Future.microtask(_restore);
    return const SessionState(restoring: true);
  }

  bool get isLocal => ref.read(authRepositoryProvider).isLocal;

  Future<void> _restore() async {
    try {
      final user = await ref.read(authRepositoryProvider).restore();
      final ends = await ref.read(authRepositoryProvider).sessionEnds();
      // A sign-in that started meanwhile wins over the saved session.
      if (ref.mounted && state.restoring) state = SessionState(user: user, ends: ends);
    } catch (e) {
      if (ref.mounted && state.restoring) state = SessionState(error: _message(e));
    }
  }

  void _leave({String? error}) {
    forgetAccountData(ref);
    state = SessionState(someoneLeft: true, error: error);
  }

  /// [asAdmin]: the Admin login tab. Errors are shown under the form.
  Future<void> signIn({required String email, required String password, bool asAdmin = false}) async {
    if (state.busy) return;
    final someoneLeft = state.someoneLeft;
    if (email.trim().isEmpty || password.isEmpty) {
      state = SessionState(error: 'Enter your email and password.', someoneLeft: someoneLeft);
      return;
    }
    state = SessionState(busy: true, someoneLeft: someoneLeft);
    try {
      final user = await ref.read(authRepositoryProvider).signIn(email: email, password: password, asAdmin: asAdmin);
      final ends = await ref.read(authRepositoryProvider).sessionEnds();
      if (!ref.mounted) return;
      forgetAccountData(ref); // pages closing after a sign-out may have asked again
      state = SessionState(user: user, openAdmin: asAdmin, someoneLeft: someoneLeft, ends: ends);
    } catch (e, st) {
      reportError(e, st);
      if (ref.mounted) state = SessionState(error: _message(e), someoneLeft: someoneLeft);
    }
  }

  /// Returns an error message, or null when the request was sent.
  Future<String?> signUp({required String name, required String email, required String password, String department = '', String reason = ''}) async {
    try {
      await ref.read(authRepositoryProvider).signUp(name: name, email: email, password: password, department: department, reason: reason);
      return null;
    } catch (e, st) {
      reportError(e, st);
      return _message(e);
    }
  }

  /// Returns an error message, or null when the password was changed.
  Future<String?> changePassword(String current, String next) async {
    try {
      await ref.read(authRepositoryProvider).changePassword(current, next);
      final ends = await ref.read(authRepositoryProvider).sessionEnds(); // a new sign-in on the server
      final user = state.user;
      if (user != null && ref.mounted) state = SessionState(user: user.copyWith(mustChangePassword: false), openAdmin: state.openAdmin, someoneLeft: state.someoneLeft, ends: ends);
      return null;
    } catch (e, st) {
      reportError(e, st);
      return _message(e);
    }
  }

  /// The hour is over.
  Future<void> end() => signOut(error: _ended);
  static const _ended = 'Your session has ended. Sign in again.';

  Future<void> signOut({String? error}) async {
    final told = ref.read(authRepositoryProvider).signOut();
    _leave(error: error); // at once, also when the server can't be reached
    try {
      await told;
    } catch (e, st) {
      reportError(e, st);
    }
  }

  String _message(Object e) {
    final s = e.toString();
    return s.replaceFirst(RegExp(r' \(\d{3}\)$'), '');
  }
}

final sessionViewModelProvider = NotifierProvider<SessionViewModel, SessionState>(SessionViewModel.new);

/// Whether the sign-in page offers "Create an account".
final signupOpenProvider = FutureProvider.autoDispose<bool>((ref) => ref.read(authRepositoryProvider).signupOpen(), retry: (_, __) => null);

/// The signed-in person's usage meter. Refreshed after each generation.
final myUsageProvider = FutureProvider.autoDispose<UsageSummary?>((ref) async {
  final signedIn = ref.watch(sessionViewModelProvider.select((s) => s.signedIn));
  if (!signedIn) return null;
  return ref.read(authRepositoryProvider).myUsage();
});
