import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';

class SessionState {
  const SessionState({this.user, this.busy = false, this.restoring = false, this.error});
  final UserProfile? user;
  final bool busy;
  final bool restoring; // checking for a saved sign-in at start-up
  final String? error;
  bool get signedIn => user != null;
}

/// Who is signed in. The router watches this to guard every page.
class SessionViewModel extends Notifier<SessionState> {
  @override
  SessionState build() {
    Future.microtask(_restore);
    return const SessionState(restoring: true);
  }

  bool get isLocal => ref.read(authRepositoryProvider).isLocal;

  Future<void> _restore() async {
    try {
      final user = await ref.read(authRepositoryProvider).restore();
      if (ref.mounted) state = SessionState(user: user);
    } catch (_) {
      if (ref.mounted) state = const SessionState();
    }
  }

  /// Local mode: [name] is just shown in the app. Server mode: NJ SSO.
  Future<void> signIn({String? name, String? email}) async {
    if (state.busy) return;
    state = const SessionState(busy: true);
    try {
      final user = await ref.read(authRepositoryProvider).signIn(name: name, email: email);
      if (ref.mounted) state = SessionState(user: user);
    } catch (e) {
      if (ref.mounted) state = SessionState(error: e.toString());
    }
  }

  Future<void> signOut() async {
    await ref.read(authRepositoryProvider).signOut();
    if (ref.mounted) state = const SessionState();
  }
}

final sessionViewModelProvider = NotifierProvider<SessionViewModel, SessionState>(SessionViewModel.new);
